# Spotify App Remote creates its package locator by reflection.
-keep class com.spotify.android.appremote.internal.ReleaseSpotifyLocator {
    public <init>();
}
