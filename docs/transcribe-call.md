# transcribe-call

`transcribe-call [lang] [device]`: live call transcription with whisper.cpp's
`whisper-stream`, capturing from the `Call Capture` aggregate device (mic plus
BlackHole) into `~/Documents/calls/<date>_<time>/transcript.txt`. Route the
call's speaker to `Call Output` (speakers plus BlackHole) first, e.g.
`setout dev.mokkenstorm.call-output`, and back with
`setout BuiltInSpeakerDevice`. One-time setup: `brew install --cask
blackhole-2ch`, then `call-devices` creates both devices; whisper.cpp lives in
`~/Developer/personal/whisper.cpp` built with `-DWHISPER_SDL2=ON` and
`patches/whisper-cpp-multichannel.patch` (downmixes multichannel capture
instead of reading channel one) and the `large-v3-turbo` model.
