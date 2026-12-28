### Model assets only — development preview

This release contains the exact verified Core ML runtime model packs for the Memes & Shi native iPhone development build. It is **not an app release** and is not evidence of successful FastWan generation on a physical iPhone.

- 13 ZIP shards, 9,551,519,315 compressed bytes; one-shard-at-a-time installation and SHA-256 verification.
- Original FastWan model: [FastVideo/FastWan2.2-TI2V-5B-FullAttn-Diffusers, Apache-2.0](https://huggingface.co/FastVideo/FastWan2.2-TI2V-5B-FullAttn-Diffusers/tree/3e187042a324f6f5fb68fd22110a78725253de8f).
- Converted for Core ML using [TWWinde/MobileDiffuser](https://github.com/TWWinde/MobileDiffuser/tree/a3b157ce8bab26a6690a9ad6169deaeca9d3110a), including its original notices and Apple stable-diffusion license.
- Tiny video decoder: [TAEHV](https://github.com/madebyollin/taehv), MIT, Copyright (c) 2025 Ollin Boer Bohan. The original license is included in [the corresponding native app source](https://github.com/crismunoz303/Memes-and-shi/blob/native-dual-model/native-app/Resources/TAEHV-LICENSE.txt). The pinned model card and upstream notices are provided in wan-runtime-notices.zip.
- No additional weight quantization was applied during verified runtime packaging. See the exact distribution and resource manifests for the inventory and hashes.
- No user photos, videos, credentials, or device data are included.
