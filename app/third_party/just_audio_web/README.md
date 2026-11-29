# just_audio_web

The web implementation of [`just_audio`][1].

[1]: ../just_audio

---
Copied from just_audio_web 0.4.16 for the music app (pubspec.yaml dependency_overrides),
with one change in `load()`: loading a new source forgets the previously cached ones.
Without it, the web app kept playing the first song after another was picked, because
just_audio 0.10 reuses its playlist's id for every setAudioSource.
