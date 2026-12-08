# Benchmarks

Measured on the dev Mac (Apple silicon, M3 Max), September 2026. These runs took
hours of machine time, so rerun them only when a change could move the numbers.
Synthetic meetings come from T-1 (`tools/make-test-meeting.sh`). Real-meeting
figures are numbers only; the meetings themselves are confidential.

## Transcription (Whisper large-v3-turbo + VAD), T-1 baseline

Words lost against the script, seed 1, 5 min:

| Preset | Lost overall | In crosstalk | In overlaps | Elsewhere |
|---|---|---|---|---|
| clean | 0.8 % | – | – | 0.8 % |
| realistic | 4.7 % | – | 29.7 % | 1.8 % |
| hard | 6.3 % | 51 % | 17.7 % | 2.5 % |
| german | 20.5 % | – | 26.3 % | 20.2 % |

- In mixed German/English meetings Whisper translates the English lines, which
  is most of the German loss.
- Crosstalk and "mhm" interjections are lost at the Whisper stage, not by
  speaker separation.

**Vocabulary (R1-3):**
- "Skyfeld / Carnet / Asan" became "Skyfield / Carnot / Ahsan" with the
  prompt.
- `--carry-initial-prompt` repeated about 18 % of the text with VAD, so it's
  off.

## Parakeet TDT v3 against Whisper (V-1), October 2026

Parakeet TDT 0.6B v3 ships with FluidAudio 0.17.1: 25 European languages,
language found on its own (no prompt, no language setting; an optional
`Language` hint only filters the script), word timings from its tokens, on
the Neural Engine. 476 MB download (int8 encoder), against 1.6 GB for Whisper
large-v3-turbo. Measured with `ASREngineEvalTests` (since E-1:
`tools/lab.sh asr whisper,parakeet --param mic-gate=none`): both tracks, the
call track diarized, Whisper as Earl runs it (auto language, names as the
prompt).

| Preset, seed | Engine | Words lost | In overlaps | Right speaker | Time, both tracks + voices |
|---|---|---|---|---|---|
| clean, 1 | Whisper | 1.2 % | – | 93.3 % | 48 s |
| | Parakeet | 1.6 % | – | 94.2 % | 8 s |
| realistic, 1 | Whisper | 3.2 % | 14.9 % | 91.2 % | 45 s |
| | Parakeet | 4.6 % | 29.7 % | 96.8 % | 11 s |
| realistic, 2 | Whisper | 2.6 % | 12.5 % | 93.0 % | 15 s |
| | Parakeet | 4.6 % | 33.0 % | 93.0 % | 9 s |
| german, 1 | Whisper | 23.7 % | 42.1 % | 94.5 % | 18 s |
| | Parakeet | 19.5 % | 34.2 % | 92.9 % | 16 s |
| mixed, 1 | Whisper | 22.7 % | 24.7 % | 88.7 % | 34 s |
| | Parakeet | 15.3 % | 26.0 % | 96.0 % | 20 s |
| mixed, 2 | Whisper | 12.6 % | 20.6 % | 97.1 % | 15 s |
| | Parakeet | 15.8 % | 39.7 % | 96.0 % | 7 s |

- `mixed` (new in V-1) is a German meeting where one person speaks only
  English. Their own words: Whisper lost 6.6 % and 4.4 %, Parakeet 4.9 % and
  5.6 %. Whisper didn't translate them here; most German-preset loss is the
  German `say` voices reading the pool's English lines, which both engines
  mangle.
- Parakeet loses twice as many words in overlaps (interjections over
  someone else).
- The first Parakeet load (compiling for the Neural Engine) took 45 s, later
  loads 0.1 s. Its own transcription is 30–60× real time, so with Parakeet
  the speaker model sets the pace.

**Real meetings** (numbers only), the same diarization for both:

| Meeting | Engine | Words | Turns | Under 3 words | Over 90 s | English sentences | Time |
|---|---|---|---|---|---|---|---|
| German, 15 min | Whisper | 1690 | 78 | 14 | 0 | 0 | 43 s |
| | Parakeet | 1806 | 85 | 14 | 0 | 1 | 23 s |
| Mixed, 46 min | Whisper | 5671 | 160 | 28 | 7 | 8 | 105 s |
| | Parakeet | 5683 | 293 | 88 | 0 | 13 | 63 s |

- Parakeet on the call track alone of four German meetings (122 min, 59 s in
  all): 1, 1, 0 and 9 English sentences where Whisper had 1, 0, 0 and 3. One
  English passage was confirmed translated into German by Whisper. Translation
  is real but rare in these meetings.
- Parakeet writes German "mhm" on the mic as "Mm-hmm" or "Uh-huh", and
  transcribes the call leaking faintly into the headset mic (about 40 dB
  under the wearer's voice; Whisper's VAD drops it), which splits the other
  side's turns (88 short turns against 28).

**Decision: keep Whisper.** Parakeet is 2–5× faster and runs cool on the
Neural Engine, but it lost more words on English in both `realistic` seeds,
won only one of two `mixed` seeds, takes no vocabulary prompt (FluidAudio's
vocabulary boosting needs a separate English CTC model for v3), and turns
German backchannels into English fillers. No FluidAudio update is needed for
any of this.

## Parakeet Ultra against Whisper, December 2026

Parakeet Ultra (Moondream's post-trained TDT v3, same 25 languages and
tokenizer) ships with FluidAudio 0.17.3 as `AsrModelVersion.ultra`: about
630 MB, int8 encoder, Neural Engine. Measured with
`tools/lab.sh asr whisper,ultra --presets realistic,mixed --param mic-gate=none`
(vendor/bin's whisper-cli); the bench reproduces this table to the tenth.

Synthetic, seed 1, 5 min:

| Preset | Engine | Words lost | In overlaps | Right speaker | Time |
|---|---|---|---|---|---|
| realistic | Whisper | 3.4 % | 11.1 % | 96.2 % | 35 s |
| | Parakeet v3 | 5.7 % | 29.3 % | 95.3 % | 15 s |
| | Ultra | 6.2 % | 34.3 % | 96.2 % | 10 s |
| mixed | Whisper | 36.2 % | 54.8 % | 94.8 % | 18 s |
| | Parakeet v3 | 15.3 % | 21.9 % | 95.8 % | 9 s |
| | Ultra | 13.7 % | 23.3 % | 95.2 % | 9 s |

Whisper's `mixed` loss is mostly one stretch of the call track it skipped.

**Real meetings** (numbers only), the same diarization for both:

| Meeting | Engine | Words | Turns | English sentences | Time |
|---|---|---|---|---|---|
| German, 29 min | Whisper | 4144 | 91 | 0 | 67 s |
| | Ultra | 4226 | 98 | 1 | 45 s |
| German, 21 min | Whisper | 2649 | 105 | 1 | 40 s |
| | Ultra | 3171 | 142 | 18 | 33 s |
| German, in person, 25 min | Whisper | 3568 | 24 | 30 | 84 s |
| | Ultra | 3866 | 23 | 1 | 22 s |
| English, 50 min | Whisper | 7551 | 64 | – | 107 s |
| | Ultra | 7807 | 67 | – | 60 s |

- Whisper translated German into English in the in-person meeting (auto
  language); Ultra never translated.
- Ultra's English sentences in German meetings are the call leaking into the
  headset mic, about 40 dB under the wearer (−66 against −24 dB), made into
  words. `--param mic-gate=vad+level` (Silero VAD, then dropping regions
  25 dB under the track's loud speech) takes the 21-min meeting from 18 to 0,
  and the wearer's own words stay: 8 short Whisper lines unmatched against 7
  with the raw mic.
- A silent call track (in person) makes the diarizer throw
  `noSpeechDetected`; the Parakeet path has to treat that as no voices.

**Decision:** Ultra with the mic gate is a candidate to replace Whisper in
the app; not switched yet.

## Real meetings audit (V-1), 34 meetings, 680 min

Read-only over the transcripts, speakers and logs. The 19 meetings recorded
since the Q-1 to Q-3 changes are counted apart where it matters.

| Problem | Measured | Fixed in V-1 |
|---|---|---|
| Voices left unnamed | 29 % of call words (median, recent meetings) | no (two names on one person: yes) |
| Words stretched over pauses VAD cut out | 151 words over 3 s, 2,505 s in all, on one 46-min call; 79 turns over 90 s, 31 % of meeting time | yes: 7 turns over 90 s → 0 on that call |
| Two speakers with the same name | 2 meetings | yes |
| English translated into German | 0–9 English sentences per German meeting (Parakeet screen) | no |
| Echo left on "Me" | about 9 lines in the 2 meetings on speakers | no |
| Call audio never captured | 1 meeting (8 min of digital silence) | the note now says so |
| Hallucinated lines, repeats | 2 lines; 13 repeated sentences, all before Q-1 | – |

- **Stretched words:** with `--vad`, whisper's one-word segments tile the
  timeline, so the word next to a cut-out pause gets the whole pause (one
  "Mhm." ran 71 s). On synthetic meetings 19 of 20 such words were really said
  at the end of their span, except a lowercase word ending a sentence, said at
  the start. `StretchedWords` moves them there. Synthetic scores barely move
  (words lost +0.2 and +0.5 points, right speaker ±0 and +0.7).
- **Voice memory scores** on real meetings: 20 matches, 0.74–0.96, median 0.91.
- **Short turns:** 194 under 3 words (10 %); 17 of 84 short call turns sit
  between two turns of the same other voice within 1 s.

## FluidAudio 0.18.5 (L-1)

`tools/lab.sh speakers pyannote --presets clean,realistic,hard,german --seeds 1,2,3`,
12 meetings × 5 min, mean over meetings:

| Version | Words lost | Right speaker |
|---|---|---|
| 0.17.3 | 10.1 % | 86.3 % |
| 0.18.5, overlapping speech kept (its default, Earl's) | 10.1 % | 88.1 % |
| 0.18.5, `--param exclusiveSegments=true` | 10.1 % | 87.5 % |

- Right speaker by preset: clean +4.8 points, hard +1.5, realistic +0.8, German +0.4.
- Golden transcripts of four real meetings: Whisper's words are unchanged;
  0.07–0.65 % of words go to another speaker. Parakeet Ultra keeps
  0.2–2.1 % more words, in short runs of 1–7, none of them repeats.
- FluidAudio is linked with its `Diarizer` trait only (diarization became a
  trait in 0.18).

## Live transcript (L-1, Nemotron streaming 1120 ms), December 2026

`tools/lab.sh live nemotron,nemotron:de-DE --set all`: four synthetic meetings
(seed 1) and four real German/English meetings (temporary copies), fed in 100 ms
slices, M3 Max. `auto` is the multilingual model, `de-DE` the Latin one with
German forced.

| Set | Engine | Words lost | Ultra words found | RTF | Lag p50 / p95 | CPU s per audio min |
|---|---|---|---|---|---|---|
| clean | auto | 3.9 % | – | 0.03 | 0.87 / 1.45 s | 4.1 |
| realistic | auto | 8.8 % | – | 0.03 | 0.89 / 1.47 s | 3.8 |
| german | auto | 38.9 % | – | 0.03 | 0.91 / 1.53 s | 3.7 |
| | de-DE | 42.1 % | – | 0.02 | 0.90 / 1.56 s | 1.8 |
| mixed | auto | 29.3 % | – | 0.02 | 0.89 / 1.51 s | 3.7 |
| | de-DE | 48.6 % | – | 0.02 | 0.88 / 1.53 s | 1.9 |
| real, 4 meetings | auto | – | 72–92 % | 0.03 | 0.84–0.95 / 1.47–1.73 s | 3.6–4.2 |
| | de-DE | – | 22–89 % | 0.02–0.04 | 0.83–1.12 / 1.46–6.04 s | 1.8–2.5 |

The gate, with `auto`:

| Check | Bar | Result |
|---|---|---|
| p95 lag | ≤ 2.5 s | 1.45–1.73 s, pass |
| RTF per track | ≤ 0.1 | 0.02–0.03, pass |
| German: `auto` against `de-DE` | within 3 points | `auto` better: 38.9 % against 42.1 % lost; Ultra words found within 0.8 points on the three German meetings, pass |
| English speaker in `mixed` | written in English | 9.9 % of their words lost (`de-DE` 62.6 %; Whisper after the call 6.6 %), pass |
| Memory over the longest meeting | flat | +3.7 MB, pass |

- `de-DE` fails on English: an English real meeting kept 22 % of Ultra's words
  with a 6 s p95 lag. `auto` is the only setting worth shipping.
- Live text loses more than the after-call engines (german 38.9 % against
  Whisper 23.7 % and Parakeet 19.5 %; mixed 29.3 % against 22.7 % and 15.3 %),
  most of it in overlapping speech (76 % of german's lost words). On real
  meetings it finds 72–92 % of Ultra's words, so it is a caption, not a
  replacement for the transcript.
- `auto` costs twice the CPU of `de-DE`, still about 6–7 % of one core per
  track. Energy on a real call is measured in Task 6.
- Quiet resets (3 s) happen 16–108 times per meeting without hurting lag.

## Speaker separation (R2-2, FluidAudio 0.17.1)

Measured with `tools/lab.sh speakers pyannote --presets clean,realistic,german,hard --seeds 1,…,9`
(pyannote's knobs as `--param threshold=…`, `fa`, `fb`, `minon`, …).

Words attributed to the right speaker, 9 seeds × 5 min:

| Preset | Right speaker |
|---|---|
| clean | 91 % |
| realistic | 94 % |
| german | 92 % |
| hard | 81 % |

**Overlaps (0.3–1 s):**
- 34 % of words inside overlaps are lost, against 1 % outside.
- Of the words kept, 89 % are attributed correctly.

**Speed:** a 60-min meeting takes 81 s for diarization and 119 s for Whisper;
run side by side, 136 s in total.

**Failure modes:**
- Similar voices (Samantha/Karen) merge, which is the main loss on `hard`.
  Lowering the AHC threshold to 0.5 fixed `hard` (+5.7 points) but
  over-splits clean meetings, so it was rejected.
- A real call split a quiet participant into 3 tiny voices (voice-print
  cosine 0.13–0.40 to the main voice, 0.52–0.63 to each other). Small-voice
  consolidation (`SpeakerConsolidation`) merges them.
- Same person across halves of a meeting: cosine ≥ 0.90. Different people:
  ≤ 0.59.

## Voice memory (R3-3)

Voice prints only (diarization, no Whisper, no LLM): 12 `realistic` meetings
of 4 min (3 seeds × enroll / later / shifted / strangers), 43 s of
diarization, about 4 min in total with `say`. `tools/lab.sh voices pyannote`.

Cosine to a stored print, voices of 10 s and more:

| Pair | Range |
|---|---|
| Same voice, later meeting | 0.95–0.99 |
| Same voice, pitch ±6 % or speed ±15 % | 0.65–0.97 |
| Other people | ≤ 0.62 |
| Karen against Samantha (the pair R2-2 merges) | 0.59–0.67 |

Thresholds 0.75 (strict) and 0.70 (name or email among the attendees),
maximum over a voice's samples, greedy one to one:

| Attendees | Known people named right | Wrong names |
|---|---|---|
| none | 85 % (100 % unshifted, 73 % shifted) | 0 |
| the people there | 92 % | 0 |
| everyone in the library, present or not | 92 % | 0 |

- 0.65 for attendees named Karen "Sarah" 3 times out of 44 when Sarah was
  invited but absent.
- The mean of the samples scored like the maximum (hardest match 0.69 vs 0.71).

## Live speaker stage (R2-5, streaming Sortformer)

Right face while exactly one remote person talks:

| Preset | Right face |
|---|---|
| clean | ~92 % |
| realistic | 67–80 % |
| hard | 74–87 % |

- A new voice gets its own face after about 1.5 s of talk.
- The active face switches about 0.4–0.5 s after the speaker changes.
- Processing takes about 0.1 s per second of audio.
- Rolling voice prints were rejected (26–53 % right).
- Sortformer tracks at most 4 voices.
- Measured with `tools/lab.sh live-speakers sortformer` (presets clean, realistic, hard; seeds 1–2).

### Nemotron 3 Diarization against it (FluidAudio 0.18.5), December 2026

`tools/lab.sh live-speakers sortformer,nemotron3` and `nemotron3:fast`, seeds 1–2,
5 min meetings, 100 ms slices, M3 Max, debug build. Nemotron 3 runs its `low`
preset (model card, 1.04 s latency, 0.72 s per call, `.all` compute units) and
`fast` (same latency, 40-frame FIFO); Sortformer is the app's fast v2.1
palettized. Nemotron's eight slots go to `LiveFaces` as they are (it takes
any slot count). Ranges are the two seeds.

| Preset | Engine | Right face | Switch | s per audio s | CPU s per audio s | Peak MB |
|---|---|---|---|---|---|---|
| clean | sortformer | 92.3–93.0 % | 0.34–0.35 s | 0.05–0.07 | 0.024–0.028 | 232–251 |
| | nemotron3 low | 83.8–85.3 % | 0.75–0.77 s | 0.07 | 0.016–0.018 | 236–256 |
| | nemotron3 fast | 83.8–85.3 % | 0.75 s | 0.03 | 0.009–0.010 | 218–238 |
| realistic | sortformer | 66.2–87.8 % | 0.40–0.53 s | 0.05 | 0.020–0.023 | 204–271 |
| | nemotron3 low | 74.1–74.6 % | 0.74–0.87 s | 0.06 | 0.015–0.017 | 207–227 |
| | nemotron3 fast | 73.7–77.1 % | 0.75–0.84 s | 0.03 | 0.009 | 258 |
| hard | sortformer | 74.1–86.2 % | 0.36–0.37 s | 0.05 | 0.021–0.023 | 203–204 |
| | nemotron3 low | 67.6–82.8 % | 0.72–0.77 s | 0.06 | 0.016 | 207 |
| | nemotron3 fast | 66.8–81.3 % | 0.76 s | 0.03 | 0.010 | 217–258 |

Mean right face: Sortformer 83.3 %, Nemotron 3 `low` 78.0 %, `fast` 78.0 %.

- Nemotron 3 returns only final frames; Sortformer also gives tentative
  ones, which the stage uses for who talks now. That probably explains most
  of the doubled switch delay (not measured separately).
- Eight slots helped once: hard-1 gave all 5 voices a face (Sortformer 4).
  realistic-1 merged a voice that Sortformer kept.
- The `verylow` preset (0.64 s) failed to download from the hub
  (`monolithic/v2`), so it was not measured.

**Verdict:** keep Sortformer. Nemotron 3 is 5 points less often right and
switches faces twice as late. It wins only on cost (`fast` uses about 40 % of
Sortformer's CPU).

## Echo cleanup (R2-4), `speakers` preset, 3 seeds, 726 own words

Measured with `tools/lab.sh echo echo --presets speakers --seeds 1,2,3` (the
old text filter's column comes from the harness before E-1).

| Method | Echo words on "Me" | Own words lost |
|---|---|---|
| Raw mic | 1714 | 14 |
| Old text filter | 25 | 40 |
| Gate + text (shipped) | 7* | 21 (2.9 %) |

\* All 7 were the user's own words, counted by the scorer's alignment. None
were call audio.

- The gate mutes 97–98 % of echo-only time and 0 % of own speech.
- It costs about 1.7 s per hour of audio.

## Meeting notes (R2-7, LM Studio)

**Synthetic.** 12 meetings (English, German, and "send me X" cases), new
prompt, thinking off:

| Model | Owners right | Right language | 30-min meeting |
|---|---|---|---|
| qwen3.8-27b (Q4_K_M) | 100 % | 12/12 | 112 s |
| bonsai-27b (ternary MLX) | 97 % | 12/12 | 83 s |
| gemma-4-e4b | 99 % | 12/12 | 40 s |

- With thinking on, owners were never better, and runs took 3.5–7× longer
  (bonsai: 292 s; qwen: 551 s on a real meeting).
- The old prompt, with the language rule only in the system prompt, gave notes
  in the right language 6–8 times out of 12.
- `reasoning_effort: "none"` is the only switch that disables thinking in LM
  Studio.

**Real 30-min German meeting**, old prompt:
- gemma wrote English and reversed who owed a chat link;
- qwen with thinking on got it right, but took 9 minutes, with the fans at
  full.

**LM Studio loading:** models loaded on demand get an 8k context. That caused
an empty summary, and it's why Earl now loads the model itself.

**Name guessing** (R2-3, `tools/lab.sh names lmstudio:<model>`, add `--param reasoning=on` for thinking):
- With attendees, 100 % precision and 83 % coverage (thinking on).
- With thinking off, it takes 16 s instead of 3–5 min, with no wrong names but
  1–2 of 4 voices named.
- A guess is only kept when the name is said right next to that speaker's
  turn. Without that check, 2 of 12 guesses were wrong.

**Notes that remember** (S-1, `tools/lab.sh notes <engine> --set series`): 3 hand-written
series meetings (an English daily, a weekly, a German daily). The earlier
meetings name items that today's transcript never mentions. gemma-4-e4b, thinking off,
about 20–25 s per meeting:
- Earlier items copied into today's Decisions or Action items: 0 in 4 runs.
- "Since last time" with the spec's wording alone: left out 2 of 3 times, and
  never marked "done". With an extra line naming the section and the
  `- Done: <to-do>` form: present in 2 of 3, with done right in 2 of 3.
- With or without context, gemma often writes action items without `[ ]`
  on these short transcripts (3 of 3 without context), so they aren't tickable.

## Built-in notes models (D-3), 2026-10-14

For Macs with no LM Studio or Ollama models: one GGUF per memory tier, run by
the bundled llama-server (b11613, `-c 32768 -ngl 999 -fa on --jinja -np 1`),
thinking off (`reasoning_effort: "none"`, checked per model: no reasoning in
the answer). `tools/lab.sh notes`, new prompt, presets realistic + german, seeds
1–6 (6-minute meetings, 12 per model; the 27B seeds 1–3). Q4_K_M from
lmstudio-community; Apache-2.0 throughout.

| Model | File | Owners right | German meetings: owners, language | s/meeting | Notes |
|---|---|---|---|---|---|
| **Qwen3.5 4B** (8 GB tier) | 2.7 GB | 85/86 (98.8 %) | 35/35, 6/6 | 11 | "Send me X" cases: 7/10 owners |
| gemma-4 E4B | 5.3 GB | 83/85 (97.6 %) | 35/36, 6/6 | 13 | |
| **Qwen3.5 9B** (16 GB tier) | 5.6 GB | 86/87 (98.9 %) | 34/35, 6/6 | 15 | "Send me X": 6/6 owners, 2 of 4 items missed |
| **gemma-4 12B** (32 GB tier) | 7.4 GB | 86/87 (98.9 %) | 36/36, 6/6 | 24 | "Send me X": 10/10 |
| Qwen3 14B | 9.0 GB | 83/86 (96.5 %) | 32/34, 6/6 | 37 | |
| **Qwen3.8 27B** (64 GB tier) | 16.8 GB | 43/43 (100 %) | 18/18, 3/3 | 49 | |

- No model under 27B reached 100 % owners: each one swapped one to three of
  about 86 owners: a task Me agreed to, written down for the person who asked,
  or a task swapped between two other people. The plan's fallback (the next smaller model that
  does) has nothing to fall back to, so each tier keeps its best.
- 16 GB tier: Qwen3.5 4B and 9B made one mistake each; the 4B led on German,
  but on the `requests` presets (built from a real meeting where a 4B gave
  "send me the link" to the person who asked) it reversed 3 of 10 owners, the
  9B none. 9B chosen.
- 8 GB tier (Macs under 16 GB): Qwen3.5 4B, the only candidate small enough;
  same owners as the 9B on these presets, but weaker on "send me X".
- 32 GB tier: gemma-4 12B ties the 9B on owners and is perfect on German
  meetings and the requests cases; Qwen3 14B was worse and slower.
- Speeds were measured with LM Studio's own 27B loaded alongside, on the M3
  Max; gemma-4 E4B ran 16 s on seeds 1–3 and 10 s on seeds 4–6, so treat
  small differences as noise.
- Qwen3 *Thinking*-2507 models were left out: they always think, and the
  reasoning ends up in the notes.

## Qwen4-35B-A3B, 2026-12-07

A mixture of experts: 35B parameters, about 3B used per token, plus a ~20B
n-gram table. Q4_K_M from lmstudio-community, 36.1 GB, of which the table is
14.1 GB. llama-server b12977 (older builds refuse its tokenizer, `qwen4`),
same flags as D-3, thinking off (`reasoning_effort: "none"`: 0 characters of
reasoning in every answer). `tools/lab.sh notes`, new prompt, seeds 1–6 of the
realistic, german, requests and requests-de presets (24 meetings), M3 Max.

| Model | Owners right | Recall | Right language | s/meeting (realistic + german) |
|---|---|---|---|---|
| **Qwen4 35B-A3B** | 147/147 (100 %) | 99.3 % | 24/24 | 14 (~55 tok/s) |
| Qwen3.8 27B (D-3) | 43/43 (100 %) | | 3/3 | 49 |

- The one miss: a task Me agreed to in a German meeting was left out (not
  given to someone else).
- **N-gram table on disk** (`--load-mode mmap --lazy-mode on -ot
  per_layer_token_embd=CPU`, german preset): same owners and language,
  15 s/meeting, 23.4 GB resident against 25.1 GB without. llama.cpp maps the
  table either way and each token reads 16 rows of it, so about 22 GB stays in
  memory, not 36. Earl counts it that way for its LM Studio advice and runs
  its built-in copy with these flags.
- **N-gram speculative decoding** (`--spec-type ngram-mod`): 5 % of drafts
  accepted, 14 s/meeting, no gain: notes rephrase, they don't copy the
  transcript.
- **MTP** (the model's own draft head): a small gain in a hand test, not
  measured here.
- Chosen for the 64 GB tier, replacing Qwen3.8 27B (still run for those who
  have it). The download doubles, 16.8 → 36.1 GB.

## Notes that remember (S-1), real weekly, qwen3.8-27b, thinking off

Notes-only replay (`EARL_REPROCESS_NOTES_ONLY=1`) of a 46-min German weekly
with 3 earlier meetings (1,378 characters of series context): about 150 s,
the same as without context.

- First prompt: 4 of 5 "Since last time" lines said "Done", one of them
  inferred ("implicitly done, nobody raised it as a blocker"), with
  explanations in brackets.
- Rule added (done must be said today, never inferred; leave out items nobody
  mentioned; one short line, no brackets): 3 lines, none marked done without
  being said, each saying what moved.

## K-1 · Notes that fit the meeting (real library, counts only)

26 meetings with notes. Before K-1 every one had Decisions (2–7) and Action
items (1–10), including the 11 where the author said ≤ 5 % of the words.

Kinds without the model: 6 stand-ups, 3 talks (a 95-invite webinar, a
46-minute "daily" that was a product demo, a guild weekly), 2 one-to-ones;
5 left to the model. qwen3.8-27b (thinking off) on those 5, ~25 s each: 5 of 5
as judged by hand (two all-hands → town hall, three coordination calls →
working). The first prompt, with the opening only, called one all-hands a
talk; start + middle + end and the voice counts fixed it.

Notes replays (notes only, temporary copies, qwen3.8-27b):

| meeting | before | after |
|---|---|---|
| webinar, author silent | 4 decisions, 3 action items (the presenter's) | talk: 10 key points, 2 Q&A, 1 for you; 172 s |
| demo "daily", author silent | 4 decisions, 3 action items | talk: 8 key points, 8 Q&A, 0 for you after the invitation filter; 84 s |
| all-hands, author silent | 3 decisions, 3 action items | town hall: 5 announcements, 2 for you (vote, try the new agent), no empty Q&A; 27 s |
| coordination call, author 1 % | 6 decisions, 6 action items | working: 4 decisions, 6 action items |

The rule "advice and 'reach out if…' aren't to-dos" was ignored above the
template and followed inside it; one German "bei Bedarf … wenden" still
slipped through, now dropped by `NotesTidy`.

## Ask Earl: tasks, not only lookups (real meeting copy, qwen3.8-27b)

Before: a ticket summary and a "what did I learn" recap of a 46-minute call
both came back "The notes don't say." (the prompt demanded a cited line per
sentence and [[none]] when unsure). After, same meeting and questions:

| question | records | answer |
|---|---|---|
| short summary for a ticket (German) | 23,100 chars | answered, 1,529 chars, 73 s |
| recap: what I learned, how they use it, where we help | 25,598 chars | answered, 3,420 chars, 9 citations, 122 s |
| a fact the meeting doesn't contain | 9,480 chars | "not found", 23 s |
| who brought up a topic | 6,483 chars | answered, 1 citation, 18 s |
