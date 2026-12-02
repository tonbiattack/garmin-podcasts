using Toybox.Application;
using Toybox.Media;
using Toybox.Time;
using Toybox.Application.Storage;
using Constants;

var podcastsProvider;

class PodcastsApp extends Application.AudioContentProviderApp {

    function initialize() {
        AudioContentProviderApp.initialize();
    }

    function initData(){
        // If the storage scheme has changed, migrate or delete the stored data
        // to avoid crashes
        var storageVersion = Storage.getValue(Constants.STORAGE_VERSION);
        if(storageVersion != Constants.STORAGE_VERSION_VALUE){
            if(storageVersion == 5){
                migrateFromVersion5();
            }else{
                Log.debug("Storage version changed! Deleting data...");
                Storage.clearValues();
            }
            Storage.setValue(Constants.STORAGE_VERSION, Constants.STORAGE_VERSION_VALUE);
        }

        // Ensure media sanity!
        Utils.purgeBadMedia();

        // Starting download in background
        $.podcastsProvider = new PodcastsProviderWrapper();
        $.podcastsProvider.getSilent();
    }

    // Migrate episodes stored with version 5 (no EPISODE_ID / EPISODE_URL)
    // to the current data layout, keeping downloaded media and playback
    // positions instead of wiping all user data.
    function migrateFromVersion5(){
        Log.debug("Migrating storage from version 5...");

        var episodes = StorageHelper.get(Constants.STORAGE_EPISODES, {});
        var episodeIds = episodes.keys();

        for(var i=0; i<episodeIds.size(); i++){
            var oldEpisode = episodes[episodeIds[i]];
            if(oldEpisode == null || oldEpisode.size() >= Constants.EPISODE_DATA_SIZE){
                continue;
            }

            var episode = new [Constants.EPISODE_DATA_SIZE];
            for(var j=0; j<oldEpisode.size(); j++){
                episode[j] = oldEpisode[j];
            }
            episodes[episodeIds[i]] = episode;
        }

        Storage.setValue(Constants.STORAGE_EPISODES, episodes);
    }

    // Get a Media.ContentDelegate for use by the system to get and iterate through media on the device
    function getContentDelegate(arg) {
        return new ContentDelegate();
    }

    // Get a delegate that communicates sync status to the system for syncing media content to the device
    function getSyncDelegate() {
        var isManual = Storage.getValue(Constants.STORAGE_MANUAL_SYNC);
        if(isManual == true){
            return new SyncDelegate();
        }else{
            return new SyncDummy();
        }
    }

    // Get the initial view for configuring playback
    function getPlaybackConfigurationView() {
        initData();
        return new MainMenu().get();
    }

    // Get the initial view for configuring sync
    function getSyncConfigurationView() {
        initData();
        return new MainMenu().get();
    }

    // Get the provider icon
    function getProviderIconInfo() {
        return new Media.ProviderIconInfo(Rez.Drawables.PlayerIcon, 0x00E2E2);
    }

    // Settings changed in GCM app
    function onSettingsChanged() {
        $.podcastsProvider = new PodcastsProviderWrapper();
        $.podcastsProvider.getSilent();
    }
}
