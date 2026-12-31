# Credits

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
https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/
