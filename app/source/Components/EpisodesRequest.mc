using Toybox.Communications;

// Fetches the episode list of a podcast from the feed-parser backend and
// converts it into the [episodeId, episode] pairs used by EpisodeDownload.
//
// This replaces the CompactLib.Utils.CompactRequest helper: the library
// resolves its loading view through its own Rez module, which is not compiled
// into this app, so those helpers throw at runtime.
class EpisodesRequest {

    private var podcastId;
    private var doneCallback;
    private var errorCallback;

    function initialize(podcastId, doneCallback, errorCallback){
        self.podcastId = podcastId;
        self.doneCallback = doneCallback;
        self.errorCallback = errorCallback;
    }

    function request(podcast){
        Communications.makeWebRequest(
            Constants.URL_FEEDPARSER_ROOT,
            {"feedUrl" => podcast[Constants.PODCAST_URL], "max" => Constants.FEEDPARSER_MAX_EPISODES},
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse));
    }

    function onResponse(responseCode, data){

        if(Utils.validResponse(responseCode)){
            doneCallback.invoke(EpisodesRequest.parse(data, podcastId));
        }else{
            if(errorCallback != null){
                errorCallback.invoke("Error " + responseCode);
            }
        }
    }

    // Convert a feed-parser response into an ordered list of
    // [episodeId, episode] pairs
    function parse(data, podcastId){

        var list = [];
        var items = null;

        if(data != null){
            items = data.get("feed");
        }

        if(items == null){
            return list;
        }

        for(var i=0; i<items.size(); i++){
            var episode = Data.parseEpisode(items[i], podcastId);
            if(episode != null){
                list.add([Data.genEpisodeId(episode), episode]);
            }
        }

        return list;
    }
}
