class_name DemoAboutText
extends RefCounted
## The texts of the about page: copies of LICENSE, CREDITS.md and the license of SunshineAtmosphere, because Godot leaves those
## files out of an exported game.
## tools/about_test.gd fails if they are no longer the same.

const LICENSE: String = """MIT License

Copyright (c) 2026 JyveAFK

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE."""

const CREDITS: String = """# Credits

What NoisyTerrain uses that was made by others. The land, trees, ground textures and its usual clouds are all made by its own code.

## Godot Engine

The game engine, with its built-in fonts and libraries. MIT license, and others for its parts: the demo's about page (L) shows them all.
https://godotengine.org/license

## SunshineAtmosphere

The sky, sun and haze that H turns on in the demo (`addons/SunshineAtmosphere`), from JyveAFK's SDFSunshine. It is made from SunshineClouds3 by David House (Bonkahe), MIT license, and Precomputed Atmospheric Scattering by Eric Bruneton, BSD license. Both are in the addon's LICENSE.txt, which must stay with it, and on the demo's about page.
https://github.com/JyveAFK/SDFSunshine
https://github.com/Bonkahe/SunshineClouds3
https://ebruneton.github.io/precomputed_atmospheric_scattering/

## WebAtmosphere

The same sky, sun and haze for the web, phones and other renderers (`addons/web_atmosphere`). It follows SunshineAtmosphere, so the same licenses apply, and its LICENSE.txt must stay with it. The way it adds up the air is after Sebastien Hillaire's paper "A Scalable and Production Ready Sky and Atmosphere Rendering Technique", Computer Graphics Forum, volume 39, number 4, 2020.
https://sebh.github.io/publications/

## SunshineSDF

The clouds that V turns on in the demo (`addons/SunshineSDF`), also from SDFSunshine and made from the same two works, so the same licenses apply. Its LICENSE.txt files must stay with it.
https://github.com/JyveAFK/SDFSunshine

## Hash Functions for GPU Rendering

The random numbers behind the detailed ground (`random4()` in `surface_noise.gdshader` and `surface_bake.gdshader`) and the tree colour patches (`tree_noise.gdshaderinc`) follow pcg4d and pcg3d from this paper by Mark Jarzynski and Marc Olano, Journal of Computer Graphics Techniques, volume 9, number 3, 2020.
https://www.jcgt.org/published/0009/03/02/

## Next Generation Post Processing in Call of Duty: Advanced Warfare

The fine pattern that trees dissolve with (`tree_dither()` in `tree_fade.gdshaderinc`), and that smooths the clouds B turns on (`ign()` in `web_cloud_march.gdshader`), is interleaved gradient noise, from this 2014 talk by Jorge Jimenez.
https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/"""

const SUNSHINE_ATMOSPHERE: String = """SunshineAtmosphere is made from the SunshineSDF clouds and Eric Bruneton's Precomputed Atmospheric Scattering.
Keep this file with it.

== SunshineSDF, and SunshineClouds3 which it is based on ==

MIT License

Copyright (c) 2025 David House
Copyright (c) 2026 JyveAFK

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

== Precomputed Atmospheric Scattering ==

Copyright (c) 2017 Eric Bruneton
Copyright (c) 2008 INRIA
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
this list of conditions and the following disclaimer in the documentation
and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its contributors
may be used to endorse or promote products derived from this software without
specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."""
