# 3DMF Converter

A standalone macOS app for exploring and converting legacy Apple QuickDraw 3D
Metafile (3DMF) models. Drop in files or folders, preview geometry, and export
in batches. The HTML gallery works offline.

## Features

- Import supported binary big-endian and text 3DMF TriMesh geometry.
- Export FBX, GLB, OBJ and STL, or render PNG and single-page PDF previews.
- Create a searchable, self-contained HTML gallery with clickable previews.
- Import supported 3DMF files directly into Blender using the included
  `io_3dmf_converter.py` add-on.

## Download and run

Download the macOS ZIP from the repository's **Releases** page when a release is
available. Unzip and move **3DMF Converter.app** to Applications or run it from
the extracted folder.

### First launch on macOS

The GitHub build is signed ad hoc and is not notarized by Apple. macOS may
therefore block the first launch. If you trust the download:

1. Try opening the app once.
2. Open **System Settings > Privacy & Security** and find the message about
   3DMF Converter near the bottom.
3. Click **Open Anyway**, authenticate if prompted, and confirm **Open**.

macOS remembers the exception for that app. A newly downloaded build may
require approval again. See [Apple's guidance](https://support.apple.com/en-us/102445)
for details. There is no need to disable Gatekeeper.

The default output folder is `Documents/3DMF Conversions` inside the current
user's home folder. Use **Change…** to choose another destination.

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

Install `io_3dmf_converter.py` from **Preferences > Add-ons > Install from
Disk…**, then enable **3DMF Importer**. Use **File > Import > QuickDraw 3D
(.3dmf)**. Select one or more 3DMF files. No external app or intermediate
FBX is required.

The importer opens an options dialog after file selection. **Unit Conversion**
sets the length represented by one source unit. The default, **1 Blender Units
(Scene)**, keeps the source coordinates unchanged. For example, select
**0.5 Meters** if one source unit represents half a meter. Set **Source Up Axis**
and **Source Forward Axis** to match the source.

**Create Root Empty** adds a selectable parent for moving, rotating and scaling
the model. **Mesh Organization** lets you keep meshes separate, join within
each group, or join all meshes per file. Joining per file flattens group
collections. Joining does not weld vertices.

**Keep Groups** preserves binary group collections when applicable. **Keep
Materials** imports supported diffuse colors, **Keep UVs** imports supported
vertex UVs, and **Keep Normals** uses source vertex normals when available.
Fallback shading applies when source normals are absent.

Text files are currently imported without group nesting. Texture images and
all material properties are not imported. Unsupported meshes may be skipped.
Check warnings and compare with the source.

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
