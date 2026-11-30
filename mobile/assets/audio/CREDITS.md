# Audio credits

## rocket_engine_loop.wav

A real recording of the Artemis II launch: NASA's SLS rocket lifting off from
Launch Complex 39B, Kennedy Space Center, on April 1, 2026.

- Title: "Artemis II Live Launch Coverage - Pad Camera Site 1
  (KSC-20260401-AU-LMM01-0001-Artemis II Live Launch Coverage Pad CS1)"
- Author: NASA Kennedy Space Center
- Source: https://commons.wikimedia.org/wiki/File:Artemis_II_Live_Launch_Coverage_-_Pad_Camera_Site_1_(KSC-20260401-AU-LMM01-0001-Artemis_II_Live_Launch_Coverage_Pad_CS1).wav
  (NASA ID KSC-20260401-AU-LMM01-0001-Artemis_II_Live_Launch_Coverage_Pad_CS1)
- Licence: public domain (PD-USGov-NASA). NASA material is not protected by
  copyright in the United States. Using it does not imply NASA endorsement.

What we did to it:

- Took 12.5 s of the steady roar from 471.0 s to 483.5 s into the recording
  (about T+1 s to T+13.5 s, after the solid rocket boosters light). It is a
  pad microphone, so there is no commentary or crowd noise.
- Converted it to mono 44.1 kHz (from 192 kHz 32-bit float) and applied a
  25 Hz high-pass filter.
- Evened out slow loudness changes with a 2 s envelope.
- Crossfaded the last 1 s onto the first 1 s with an equal-power crossfade, so
  it makes a seamless 11.5 s loop.
- Normalised it to a -1 dBFS peak and saved it as dithered 16-bit PCM WAV.

## countdown_liftoff.wav

Countdown voice ("3, 2, 1, liftoff"). This file was not changed.
