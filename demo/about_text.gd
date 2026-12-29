class_name DemoAboutText
extends RefCounted
## The texts of the about page: copies of LICENSE and CREDITS.md, because Godot leaves those two files out of an exported game.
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

What NoisyTerrain uses that was made by others. The land, trees, ground textures and clouds are all made by its own code.

## Godot Engine

The game engine, with its built-in fonts and libraries. MIT license, and others for its parts: the demo's about page (L) shows them all.
https://godotengine.org/license

## Hash Functions for GPU Rendering

The random numbers behind the detailed ground (`random4()` in `surface_noise.gdshader` and `surface_bake.gdshader`) and the tree colour patches (`tree_noise.gdshaderinc`) follow pcg4d and pcg3d from this paper by Mark Jarzynski and Marc Olano, Journal of Computer Graphics Techniques, volume 9, number 3, 2020.
https://www.jcgt.org/published/0009/03/02/

## Next Generation Post Processing in Call of Duty: Advanced Warfare

The fine pattern that trees dissolve with (`tree_dither()` in `tree_fade.gdshaderinc`) is interleaved gradient noise, from this 2014 talk by Jorge Jimenez.
https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/"""
