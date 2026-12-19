# transcribe-call

`transcribe-call [lang] [device]` runs live call transcription with
whisper.cpp's `whisper-stream`. It captures from the `Call Capture` aggregate
device (mic plus BlackHole) into
`~/Documents/calls/<date>_<time>/transcript.txt`.

Route the call's speaker to `Call Output` (speakers plus BlackHole) first, for
example with `setout dev.mokkenstorm.call-output`, and switch back with
`setout BuiltInSpeakerDevice`.

One-time setup:

- Install BlackHole: `brew install --cask blackhole-2ch`.
- Run `call-devices` to create both devices.
- Build whisper.cpp in `~/Developer/personal/whisper.cpp` with
  `-DWHISPER_SDL2=ON` and `patches/whisper-cpp-multichannel.patch` (downmixes
  multichannel capture instead of reading channel one), using the
  `large-v3-turbo` model.
