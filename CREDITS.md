# Credits

What NoisyTerrain uses that was made by others. The land, trees, ground textures and clouds are all made by its own code.

## Godot Engine

The game engine, with its built-in fonts and libraries. MIT license, and others for its parts: the demo's about page (L) shows them all.
https://godotengine.org/license

## Hash Functions for GPU Rendering

The random numbers behind the detailed ground (`random4()` in `surface_noise.gdshader` and `surface_bake.gdshader`) follow pcg4d from this paper by Mark Jarzynski and Marc Olano, Journal of Computer Graphics Techniques, volume 9, number 3, 2020.
https://www.jcgt.org/published/0009/03/02/
