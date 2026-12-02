# Attribution

Portions of Zengy's PBR rendering math are adapted from Kajiya, developed by
Embark Studios, at commit
[`9fdec0f074f9f822d395f9cfd041b58749e32303`](https://github.com/EmbarkStudios/kajiya/tree/9fdec0f074f9f822d395f9cfd041b58749e32303).

The upstream source file is `assets/shaders/inc/brdf.hlsl`. Adapted portions
include GGX visible-normal sampling and height-correlated Smith GGX masking,
translated and adjusted for Zengy's Zig/WGSL renderer. See [PORTING.md](PORTING.md)
for destinations and adaptation details. This port is distributed under the
MIT License; the upstream MIT and Apache-2.0 license texts are included here.
