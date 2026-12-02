using Toybox.WatchUi;
using Toybox.System;
using Toybox.Communications;
using Toybox.Cryptography;
using Toybox.StringUtil;

class Data {

    function parseEpisode(data, podcastId){

        var episode = new [Constants.EPISODE_DATA_SIZE];

        episode[Constants.EPISODE_PODCAST] = podcastId;
        episode[Constants.EPISODE_TITLE] = data[0];
        episode[Constants.EPISODE_DATE] = data[1];

        // Media and duration CAN be null!
        // FIXME: This check is a good idea, but it can trip the watchdog!
        // for(var i=0; i<Constants.EPISODE_DATA_SIZE-2; i++){
        //     if(episode[i] == null){
        //         return null;
        //     }
        // }

        return episode;
    }

    function parsePodcast(data, url){

        var podcast = new [Constants.PODCAST_DATA_SIZE];

        podcast[Constants.PODCAST_URL] = url;
        podcast[Constants.PODCAST_ARTWORK] = data.get("image");
        podcast[Constants.PODCAST_TITLE] = data.get("title");

        // FIXME: This check is a good idea, but it can trip the watchdog!
        // for(var i=0; i<Constants.PODCAST_DATA_SIZE; i++){
        //     if(podcast[i] == null){
        //         return null;
        //     }
        // }

        return podcast;
    }

    function genPodcastId(podcast){
        return Utils.hash(podcast[Constants.PODCAST_URL]);
    }

    function genEpisodeId(episode){

        // Episodes coming from local MP3 servers have a stable, explicit id
        // based on the file name, so the episode keeps its playback position
        // even if the file is re-added or the list order changes.
        var id = episode[Constants.EPISODE_ID];
        if(id != null){
            return id;
        }

        return episode[Constants.EPISODE_PODCAST] + "_" + episode[Constants.EPISODE_DATE];
    }
}