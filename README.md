# 3DMF Converter

A standalone macOS app for exploring and converting legacy Apple QuickDraw 3D
Metafile (3DMF) models. Drop in files or folders, preview geometry, and export
in batches. The HTML gallery works offline.

## Features

- Import supported binary big-endian and text 3DMF TriMesh geometry.
- Export FBX, GLB, OBJ and STL, or render PNG and single-page PDF previews.
- Create a searchable, self-contained HTML gallery with clickable previews.
- Import supported 3DMF files directly into Blender using the included `io_3dmf_converter.py` add-on.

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

Install `io_3dmf_converter.py` from **Preferences > Add-ons > Install from Disk…**, then enable **3DMF Importer**. Use **File > Import > QuickDraw 3D (.3dmf)**. Select one or more 3DMF files. No external app or intermediate FBX is required.

Import options include scale, source up axis, binary group collections, diffuse materials, UVs, and flat, smooth or angle-based shading. Shading calculates normals in Blender. Original custom normals and texture images are not yet imported. Text files are imported without group nesting. Unsupported meshes may be skipped. Check warnings and compare with the source.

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
- `io_3dmf_converter.py` — direct 3DMF Blender importer
- `tests/` — synthetic test fixture

## Releases and support

The workflow builds on pushes and creates a downloadable release when a
`v*` tag is pushed. This is a small, best-effort preservation utility.
No ongoing support or compatibility guarantee is implied.

## License

A project license has not yet been selected. Public visibility alone does not
grant permission to reuse or redistribute the code. Check the repository's
license before reuse.
