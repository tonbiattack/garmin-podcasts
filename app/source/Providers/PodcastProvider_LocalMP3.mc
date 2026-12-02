using Toybox.Communications;
using Toybox.Lang;
using Toybox.WatchUi;
using Toybox.Application;
using Toybox.Application.Storage;

// Podcasts provider backed by a small HTTP server running on the local network
// (see server/local-mp3/README.md).
//
// The Connect IQ app cannot read files that were copied to the watch over USB:
// audio content can only enter the app through Communications.makeWebRequest
// (see the Connect IQ "Audio Content Provider" FAQ). This provider exposes an
// arbitrary set of MP3 files as a single podcast, so the existing download,
// queue and playback-position code works unchanged.
//
// The server must publish an index at <serverUrl>/index.json:
//
//   {
//     "name": "My MP3s",
//     "artwork": "cover.jpg",
//     "tracks": [
//       {"file": "episode-001.mp3", "title": "Episode 001", "duration": 1800},
//       "episode-002.mp3"
//     ]
//   }
class PodcastsProvider_LocalMP3 extends PodcastsProviderBase {

    const INDEX_FILE = "index.json";

    private var pendingEpisodesCallback;
    private var pendingErrorCallback;

    function initialize(){
        PodcastsProviderBase.initialize(true);
    }

    function valid(){
        // An empty URL is reported by download() with a specific message
        return true;
    }

    // Base URL of the local MP3 server, without the trailing slash
    function getServerUrl(){

        var url = Application.getApp().getProperty("settingLocalServerUrl");

        if(url == null){
            return null;
        }

        url = url.toString();

        while(url.length() > 0 && url.substring(url.length()-1, url.length()).equals("/")){
            url = url.substring(0, url.length()-1).toString();
        }

        if(url.length() == 0){
            return null;
        }

        return url;
    }

    function download(){

        var url = getServerUrl();

        if(url == null){
            error(WatchUi.loadResource(Rez.Strings.errorNoLocalServerUrl));
            return;
        }

        var request = new LocalIndexRequest(url, method(:onIndex), method(:onIndexError));
        request.request();
    }

    function onIndex(podcast, episodes){
        Log.debug("Local MP3: " + episodes.size() + " track(s) indexed");

        // The local MP3 server is the single "podcast" of this provider
        podcasts = {};
        podcasts[Data.genPodcastId(podcast)] = podcast;
        Storage.setValue(Constants.STORAGE_SUBSCRIBED, podcasts);

        done(podcasts);
    }

    function onIndexError(msg){
        error(msg);
    }

    function getEpisodes(podcast, doneCallback, errorCallback){

        var url = getServerUrl();

        if(url == null){
            errorCallback.invoke(WatchUi.loadResource(Rez.Strings.errorNoLocalServerUrl));
            return;
        }

        pendingEpisodesCallback = doneCallback;
        pendingErrorCallback = errorCallback;

        var request = new LocalIndexRequest(url, method(:onEpisodes), method(:onEpisodesError));
        request.request();
    }

    function onEpisodes(podcast, episodes){

        var callback = pendingEpisodesCallback;

        pendingEpisodesCallback = null;
        pendingErrorCallback = null;

        // Keep the stored subscription aligned with the current index
        podcasts = {};
        podcasts[Data.genPodcastId(podcast)] = podcast;
        Storage.setValue(Constants.STORAGE_SUBSCRIBED, podcasts);

        callback.invoke(episodes);
    }

    function onEpisodesError(msg){

        var callback = pendingErrorCallback;

        pendingEpisodesCallback = null;
        pendingErrorCallback = null;

        callback.invoke(msg);
    }

    function add(podcast, doneCallback, errorCallback){
        invokeDone();
    }

    function remove(podcast, doneCallback, errorCallback){
        PodcastsProviderBase.remove(podcast, doneCallback, errorCallback);
        invokeDone();
    }
}

// Fetches and parses <serverUrl>/index.json
class LocalIndexRequest {

    private var serverUrl;
    private var doneCallback;
    private var errorCallback;

    function initialize(serverUrl, doneCallback, errorCallback){
        self.serverUrl = serverUrl;
        self.doneCallback = doneCallback;
        self.errorCallback = errorCallback;
    }

    function request(){

        Log.debug("Local MP3: requesting " + serverUrl + "/index.json");

        Communications.makeWebRequest(
            serverUrl + "/index.json",
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse));
    }

    function onResponse(responseCode, data){

        if(responseCode != 200 || data == null){
            Log.debug("Local MP3: index request failed (" + responseCode + ")");
            errorCallback.invoke(WatchUi.loadResource(Rez.Strings.errorLocalIndex) + " (" + responseCode + ")");
            return;
        }

        doneCallback.invoke(parsePodcast(data), parseEpisodes(data));
    }

    function parsePodcast(data){

        var podcast = new [Constants.PODCAST_DATA_SIZE];

        podcast[Constants.PODCAST_URL] = serverUrl;

        var name = data.get("name");
        podcast[Constants.PODCAST_TITLE] = (name == null) ? WatchUi.loadResource(Rez.Strings.localMP3DefaultName) : name.toString();

        var artwork = data.get("artwork");
        if(artwork != null){
            podcast[Constants.PODCAST_ARTWORK] = resolve(artwork.toString());
        }

        return podcast;
    }

    // Build [episodeId, episode] pairs. The episode id is derived from the
    // file name, so a track keeps its playback position across restarts and
    // index reorderings.
    function parseEpisodes(data){

        var list = [];
        var podcastId = Utils.hash(serverUrl);
        var tracks = data.get("tracks");

        if(tracks == null){
            return list;
        }

        for(var i=0; i<tracks.size(); i++){

            var track = tracks[i];
            var file = null;
            var title = null;
            var duration = null;

            if(track instanceof Lang.Dictionary){
                file = track.get("file");
                title = track.get("title");
                duration = track.get("duration");
            }else if(track != null){
                file = track;
            }

            if(file == null){
                continue;
            }

            var fileName = file.toString();
            var episode = new [Constants.EPISODE_DATA_SIZE];

            episode[Constants.EPISODE_PODCAST] = podcastId;
            episode[Constants.EPISODE_TITLE] = (title == null) ? fileName : title.toString();
            // Ordering only: a negative index keeps the index.json order when
            // the queue is sorted newest first
            episode[Constants.EPISODE_DATE] = -i;
            episode[Constants.EPISODE_IN_QUEUE] = true;
            episode[Constants.EPISODE_ID] = podcastId + "_" + Utils.hash(fileName);
            episode[Constants.EPISODE_URL] = resolve(fileName);

            if(duration != null){
                episode[Constants.EPISODE_DURATION] = duration.toNumber();
            }

            list.add([episode[Constants.EPISODE_ID], episode]);
        }

        return list;
    }

    // Turn a relative reference from index.json into an absolute URL
    function resolve(path){

        if(path.length() >= 7 && path.substring(0, 7).equals("http://")){
            return path;
        }

        if(path.length() >= 8 && path.substring(0, 8).equals("https://")){
            return path;
        }

        if(path.length() > 0 && path.substring(0, 1).equals("/")){
            return serverUrl + path;
        }

        return serverUrl + "/" + path;
    }
}
