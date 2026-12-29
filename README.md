# 3DMF Converter

A standalone macOS app for exploring and converting legacy Apple QuickDraw 3D
Metafile (3DMF) models. Drop in files or folders, preview geometry, and export
in batches. The HTML gallery works offline.

## Features

- Import supported binary big-endian and text 3DMF TriMesh geometry.
- Export FBX, GLB, OBJ and STL, or render PNG and single-page PDF previews.
- Create a searchable, self-contained HTML gallery with clickable previews.
- Import exported FBX files into separate Blender collections using the included
  `studio_3dmf_collections.py` add-on. Binary group nesting is represented by
  numbered FBX parents and can be organized into nested collections.

## Download and run

Download the macOS ZIP from the repository's **Releases** page when a release is
available. Unzip and move **3DMF Converter.app** to Applications or run it from
the extracted folder. Local builds are ad-hoc signed. If macOS blocks an
unnotarized download, use the normal Finder Open or Privacy & Security flow
if you trust the source.

## Build from source

Requires macOS 14 or later and Xcode with the macOS SDK and command-line tools.

```sh
./scripts/build-macos.sh
open "build/3DMF Converter.app"
```

The script builds for the host architecture and signs the app locally. It uses
a static ICNS fallback. To build with the layered Icon Composer document, open
`3DMFConverter.xcodeproj` in a recent Xcode and build the **3DMFConverter**
scheme for My Mac. The native icon requires Xcode's asset compiler. The script
build does not include dynamic Liquid Glass appearances.

To run a quick conversion test after building

```sh
"build/3DMF Converter.app/Contents/MacOS/3DMFConverter" \
  --convert tests/triangle.3dmf build/test-output PNG,PDF,FBX,GLB,OBJ,STL
```

## Blender

This add-on imports **FBX files only**. Convert your 3DMF files to FBX with
the standalone app first. The Blender file browser will show only FBX files.

In Blender, open **Preferences > Add-ons**, choose **Install from Disk…**
from the menu, select `studio_3dmf_collections.py`, and enable **FBX Collections
(3DMF Converter)**. Then use **File > Import > FBX Collections**. Reconvert the source
with this version before importing if you need group nesting. The add-on
creates collections for numbered groups by default.

## Limitations

This is an experimental converter. It handles a subset of 3DMF and is not a
complete QuickDraw 3D implementation.

- Geometry is limited to supported TriMesh structures. Unsupported meshes may
  be skipped. Verify output against the source.
- Binary group nesting is represented in FBX using generated names. Text
  files are currently flattened. References and transforms are not fully
  reconstructed.
- Some binary textures can be extracted as PNG, but are not automatically
  assigned to exported materials. Text textures are not extracted.
- UVs are carried through when supported. Original normals and all material
  properties are not guaranteed to be preserved.
- Previews use a studio renderer. PDF previews contain a raster image.

No third-party architectural models are distributed with this repository.
The small triangle fixture was created for testing.

## Project layout

- Swift sources — app, readers, exporters and preview rendering
- `3DMFConverter.xcodeproj` — native Xcode project
- `Convert3dmf_app-v3.icon` — layered Icon Composer source
- `Resources/` — static icon for the command-line build
- `studio_3dmf_collections.py` — Blender import add-on
- `tests/` — synthetic test fixture

## Releases and support

The workflow builds on pushes and creates a downloadable release when a
`v*` tag is pushed. This is a small, best-effort preservation utility.
No ongoing support or compatibility guarantee is implied.

## License

A project license has not yet been selected. Public visibility alone does not
grant permission to reuse or redistribute the code. Check the repository's
license before reuse.
