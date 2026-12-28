# Memes & Shi — on-device video generation decision (2026-12-27)

## Non-negotiable product acceptance criteria
- No paid API, subscription, credit balance, server-side GPU dependency, or daily generation cap.
- Import a user-selected reference video; preserve its soundtrack in the final exports.
- Produce three distinct **newly synthesized** visual narratives, not crops, filters, slideshow effects, or reused SceneKit animations.
- Export three playable MP4 files from the same iOS app, signable as an IPA.
- No success state unless model inference actually ran and generated new frames.
- Test on iPhone 16 Pro, including thermals, memory, battery, model storage and clip synchronization.

## Primary candidate: MobileDiffuser Wan2.2 branch
Research project: https://twwinde.github.io/mobilediffuser-project-page/
Project reports 81 frames at 832×480 in ~110 seconds on iPhone 15 Pro, with 10.9 GB converted Core ML assets, ~20-minute first-run compilation, and manual transfer of video model files. These are developer claims, not verified by Memes & Shi tests.

**Important:** https://github.com/TWWinde/MobileDiffuser currently describes a newer MLX-focused rewrite with image generation; do not assume the reported Core ML Wan video pipeline exists on its default branch. Find the specific historical revision/branch and confirm downloadable assets before integrating.

## Secondary candidate: MobileI2V
https://github.com/hustvl/MobileI2V
Its README documents Core ML conversion and an Xcode demo but requires Transformer, VAEEncoder and VAEDecoder model packages. Image-to-video is not a substitute for text-guided three-scene storytelling unless a separate image-generation stage creates genuinely different starting images.

## Required architecture
1. Reference importer and audiovisual timeline analyzer.
2. Three distinct storyboard prompts, each with independent character, location and action specifications.
3. Pluggable `VideoGenerator` interface; real on-device inference only. Fail closed when weights/runtime unavailable.
4. Segment-based video generation and stitching for references longer than one model clip.
5. AVFoundation finalization using original source audio, with timing validation.
6. User-visible progress, cancellation, disk space checks and background/thermal handling.
7. Existing iOS bundle identifier and existing GitHub Actions IPA build path retained.

## Release gates
- [ ] Confirm accessible Wan video branch and complete reproducible weights/conversion instructions.
- [ ] Confirm runtime license and model-weight license for intended use.
- [ ] Implement and run model inference on a physical iPhone 16 Pro.
- [ ] Verify 3 non-identical, newly synthesized videos against one actual uploaded reference.
- [ ] Confirm soundtrack timing and export codec compatibility.
- [ ] Measure app/model storage, memory, heat, power and generation time.
- [ ] Build unsigned IPA in GitHub Actions, inspect artifact and install via signer.
- [ ] Do not advertise free unlimited quality/performance until device tests pass.

## Current status
Research only; not a completed integration or tested IPA. Previous v3 pipeline tests did not generate AI video.
