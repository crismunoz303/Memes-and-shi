# Memes & Shi v1.2 — reference-driven generation acceptance contract

## User outcome
Given an uploaded reference video, generate a genuinely new comedic video with new scenes, characters and dialogue that captures its pacing, humor and editing grammar. Never return a canned demo as if generated.

## Pipeline
1. Import video, preserve source; extract timestamps, shots, audio segments and metadata.
2. Analyze shot boundaries, transcript (when present), speech/music/SFX timing, humor beats, scene descriptions and edit rhythm. Record uncertainty; do not assume unsupported visual understanding.
3. Create a structured *new* concept with scene-by-scene prompts, duration, dialogue, transitions, audio plan, and a trace of which reference traits informed it. Avoid reproducing protected dialogue or original characters.
4. Generate distinct visuals using a configured, consented external video provider; allow original user-provided footage only where explicitly selected. Do not substitute a static animation/preset when generation is unavailable.
5. Synthesize optional Fenrir narration or select licensed/user-owned audio; mix and align to scene timing.
6. Assemble MP4 with synchronized scene cuts, audio, and captions; validate file decode, duration, audible speech and scene diversity.
7. Surface provider pricing, quotas, and failures *before* generation; never imply unlimited free service.

## Acceptance tests (release-blocking)
- Upload a reference not included in any fixtures and produce three independently seeded concepts.
- Three outputs must have different scripts, scenes and visual content, not just filenames, captions or voices.
- Visual scene output must correspond to each concept; inspect decoded frames at multiple timestamps.
- Verify audio intelligibility and A/V synchronization, and report actual tested values.
- No hardcoded sample scene may be returned on a provider error; display an actionable failure instead.
- Confirm iOS upload, generation, playback and export on a real device; simulator checks alone are insufficient.
- Package and verify an unsigned IPA; publish size and SHA-256 of the actual IPA, not just artifact ZIP.
- No release labeled complete until these tests pass with evidence.

## Implementation status
Specification only. The existing successful v1.1 workflow confirms an IPA artifact, not reference-driven generation. v1.2 implementation, provider selection and tests remain pending.

## Clarified primary behavior — current-upload audio preservation
- Every new upload is the sole active visual reference for that generation; invalidate prior reference analysis, frame assets, scene prompts, and cached outputs. Cache keys must include the current source content hash.
- **Default audio mode: Preserve original audio unchanged.** Extract the uploaded video's audio and mux it into each generated visual variant at the same timestamps, preserving dialogue, music, sound effects, and comedic rhythm. Do not replace it with Fenrir unless the user explicitly selects new narration.
- Generate three genuinely different *visual* variants based on the current uploaded video's scene/action timing and style. All three may deliberately share the identical source audio.
- Verify the output audio matches the current upload (allowing only necessary codec conversion), has no drift, and is not audio from a previous upload.
- If the user does not have rights to reuse an audio track, warn about potential platform copyright claims; do not imply that uploading grants reuse rights.
