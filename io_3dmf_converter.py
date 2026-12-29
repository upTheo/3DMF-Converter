"""Import supported QuickDraw 3D Metafiles directly into Blender.

The binary reader follows this project's Swift reader. No external executable
or intermediate OBJ/FBX is required.
"""
bl_info = {
    "name": "3DMF Importer",
    "author": "3DMF Converter",
    "version": (1, 0, 0),
    "blender": (4, 2, 0),
    "location": "File > Import > QuickDraw 3D (.3dmf)",
    "description": "Import supported binary and text 3DMF TriMesh geometry",
    "category": "Import-Export",
}

import math
import os
import re
import struct


def _finite(values):
    return all(math.isfinite(v) for v in values)


class BinaryReader:
    def __init__(self, data):
        self.data = data
        self.group_number = 0
        self.skipped = 0
        self.meshes = []

    def uint(self, pos, width=4):
        return int.from_bytes(self.data[pos:pos + width], "big")

    def floats(self, pos, count):
        return struct.unpack_from(">" + str(count) + "f", self.data, pos)

    def chunks(self, start, end):
        pos = start
        while pos < end:
            if pos + 8 > end:
                raise ValueError("Invalid 3DMF chunk boundary")
            tag = self.data[pos:pos + 4]
            size = self.uint(pos + 4)
            if size > end - pos - 8:
                raise ValueError("Invalid 3DMF chunk size")
            yield tag, pos + 8, pos + 8 + size
            pos += 8 + size

    def color(self, chunks, depth=0):
        if depth > 64:
            return None
        for tag, start, end in chunks:
            if tag == b"kdif" and end - start == 12:
                rgb = self.floats(start, 3)
                if _finite(rgb):
                    return tuple(min(1.0, max(0.0, v)) for v in rgb)
            if tag == b"cntr":
                found = self.color(self.chunks(start, end), depth + 1)
                if found is not None:
                    return found
        return None

    def mesh(self, start, end, siblings, path):
        if end - start < 52:
            raise ValueError("Incomplete TriMesh")
        nt, nta, ne, nea, np = struct.unpack_from(">5I", self.data, start)
        if nt > 20000000 or np > 20000000 or ne > 30000000 or nta or nea:
            raise ValueError("Unsupported TriMesh attributes or size")
        width = lambda n: 1 if n < 256 else 2 if n < 65536 else 4
        w, ew = width(np), width(nt)
        point_start = start + 24 + nt * 3 * w + ne * (2 * w + 2 * ew)
        if point_start + np * 12 + 28 != end:
            raise ValueError("Unsupported TriMesh layout")
        indices = [self.uint(start + 24 + i * w, w) for i in range(nt * 3)]
        if any(i >= np for i in indices):
            raise ValueError("Invalid vertex index")
        points = self.floats(point_start, np * 3)
        if not _finite(points):
            raise ValueError("Non-finite coordinates")
        uv = None
        color = None
        for tag, a, b in siblings:
            if tag == b"atar" and b - a == 20 + np * 8:
                if self.uint(a) == 1 and self.uint(a + 8) == 2:
                    values = self.floats(a + 20, np * 2)
                    if _finite(values):
                        uv = values
            if tag == b"cntr" and color is None:
                color = self.color(self.chunks(a, b))
        self.meshes.append((points, indices, uv, color or (0.8, 0.8, 0.8), tuple(path)))

    def visit(self, start, end, inherited=(), depth=0):
        if depth > 64:
            raise ValueError("Excessive 3DMF nesting")
        path = list(inherited)
        for tag, a, b in self.chunks(start, end):
            if tag == b"bgng":
                self.group_number += 1
                path.append("Group_%03d" % self.group_number)
            elif tag == b"endg":
                if len(path) > len(inherited):
                    path.pop()
            elif tag == b"cntr":
                sub = list(self.chunks(a, b))
                if sub and sub[0][0] == b"tmsh":
                    try:
                        self.mesh(sub[0][1], sub[0][2], sub[1:], path)
                    except (ValueError, struct.error):
                        self.skipped += 1
                else:
                    self.visit(a, b, path, depth + 1)
            elif tag == b"tmsh":
                try:
                    self.mesh(a, b, [], path)
                except (ValueError, struct.error):
                    self.skipped += 1

    def read(self):
        if len(self.data) < 24 or self.data[:4] != b"3DMF":
            raise ValueError("Expected a big-endian binary 3DMF")
        self.visit(24, len(self.data))
        return self.meshes, self.skipped


def read_text(data):
    try:
        source = data.decode("utf-8")
    except UnicodeDecodeError:
        source = data.decode("mac_roman")
    source = re.sub(r"#[^\r\n]*", "", source)
    matches = list(re.finditer(r"\bTriMesh\s*\(([^()]*)\)", source))
    meshes, skipped = [], 0
    for n, match in enumerate(matches):
        try:
            words = match.group(1).split()
            nt, nta, ne, nea, np = map(int, words[:5])
            if not (0 <= nt < 20000000 and 0 <= ne < 30000000
                    and 0 < np < 20000000 and nta == nea == 0):
                raise ValueError()
            p = 6 + nt * 3 + ne * 4
            if p + np * 3 > len(words):
                raise ValueError()
            indices = list(map(int, words[6:6 + nt * 3]))
            points = list(map(float, words[p:p + np * 3]))
            if any(i < 0 or i >= np for i in indices) or not _finite(points):
                raise ValueError()
            following = source[match.end():matches[n + 1].start() if n + 1 < len(matches) else len(source)]
            rgb = (0.8, 0.8, 0.8)
            color = re.search(r"\bDiffuseColor\s*\(([^()]*)\)", following)
            if color:
                vals = list(map(float, color.group(1).split()))
                if len(vals) == 3 and _finite(vals):
                    rgb = tuple(min(1.0, max(0.0, v)) for v in vals)
            uv = None
            for attr in re.finditer(r"\bAttributeArray\s*\(([^()]*)\)", following):
                vals = attr.group(1).split()
                if len(vals) == 5 + np * 2 and vals[0] == "1" and vals[2] == "2":
                    coords = list(map(float, vals[5:]))
                    if _finite(coords):
                        uv = coords
                        break
            meshes.append((points, indices, uv, rgb, ()))
        except (ValueError, IndexError):
            skipped += 1
    return meshes, skipped


def read_3dmf(data):
    if data.startswith(b"3DMetafile"):
        meshes, skipped = read_text(data)
    else:
        meshes, skipped = BinaryReader(data).read()
    if not meshes:
        raise ValueError("No supported TriMesh geometry found")
    return meshes, skipped


import bpy
from bpy.props import BoolProperty, CollectionProperty, EnumProperty, FloatProperty, StringProperty
from bpy_extras.io_utils import ImportHelper


class IMPORT_SCENE_OT_quickdraw_3dmf(bpy.types.Operator, ImportHelper):
    bl_idname = "import_scene.quickdraw_3dmf"
    bl_label = "Import QuickDraw 3D"
    bl_options = {"REGISTER", "UNDO"}
    filename_ext = ".3dmf"
    filter_glob: StringProperty(default="*.3dmf;*.3DMF", options={"HIDDEN"})
    files: CollectionProperty(type=bpy.types.OperatorFileListElement, options={"SKIP_SAVE"})
    directory: StringProperty(subtype="DIR_PATH")
    scale: FloatProperty(name="Scale", description="Multiply source coordinates", default=1.0, min=0.000001)
    axis: EnumProperty(name="Source axes", items=[
        ("Y_UP", "Y up", "Convert Y up to Blender Z up"),
        ("Z_UP", "Z up", "Keep source coordinates unchanged"),
    ], default="Y_UP")
    groups: BoolProperty(name="Create group collections", default=True,
                         description="Recreate available binary group nesting")
    materials: BoolProperty(name="Create diffuse materials", default=True)
    uvs: BoolProperty(name="Import UVs", default=True)
    shading: EnumProperty(name="Shading", items=[
        ("FLAT", "Flat", "Keep each triangle flat"),
        ("ANGLE", "Smooth by angle", "Smooth adjacent faces below the sharp angle"),
        ("SMOOTH", "Smooth", "Smooth all faces of each mesh"),
    ], default="ANGLE")
    sharp_angle: FloatProperty(name="Sharp angle", subtype="ANGLE",
                               default=math.radians(30), min=0, max=math.pi)

    def execute(self, context):
        # Blender may populate only filepath for a single selection.
        paths = [os.path.join(self.directory, item.name) for item in self.files]
        if not paths or not self.directory:
            paths = [self.filepath] if self.filepath else []
        if not paths or not all(os.path.isfile(p) and p.lower().endswith(".3dmf") for p in paths):
            self.report({"ERROR"}, "Select one or more 3DMF files")
            return {"CANCELLED"}
        successes = 0
        for path in paths:
            try:
                with open(path, "rb") as stream:
                    meshes, skipped = read_3dmf(stream.read())
                root = bpy.data.collections.new(os.path.splitext(os.path.basename(path))[0])
                context.scene.collection.children.link(root)
                collections = {(): root}
                palette = {}
                for number, (points, indices, uv, rgb, group) in enumerate(meshes, 1):
                    owner = root
                    if self.groups:
                        for depth in range(1, len(group) + 1):
                            key = group[:depth]
                            if key not in collections:
                                collections[key] = bpy.data.collections.new(key[-1])
                                owner.children.link(collections[key])
                            owner = collections[key]
                    verts = []
                    for i in range(0, len(points), 3):
                        x, y, z = points[i:i + 3]
                        coord = (x, -z, y) if self.axis == "Y_UP" else (x, y, z)
                        verts.append(tuple(v * self.scale for v in coord))
                    faces = [tuple(indices[i:i + 3]) for i in range(0, len(indices), 3)]
                    mesh = bpy.data.meshes.new("Mesh_%03d" % number)
                    mesh.from_pydata(verts, [], faces)
                    mesh.update()
                    if self.shading != "FLAT":
                        for polygon in mesh.polygons:
                            polygon.use_smooth = True
                        if self.shading == "ANGLE":
                            # Mark boundaries between faces with a large angle.
                            adjacent = {}
                            for polygon in mesh.polygons:
                                for key in polygon.edge_keys:
                                    adjacent.setdefault(tuple(sorted(key)), []).append(polygon.normal.copy())
                            limit = math.cos(self.sharp_angle)
                            for edge in mesh.edges:
                                normals = adjacent.get(tuple(sorted(edge.vertices)), ())
                                if len(normals) != 2 or normals[0].dot(normals[1]) < limit:
                                    edge.use_edge_sharp = True
                        mesh.update()
                    obj = bpy.data.objects.new(mesh.name, mesh)
                    owner.objects.link(obj)
                    if self.uvs and uv:
                        layer = mesh.uv_layers.new(name="UVMap")
                        for loop in mesh.loops:
                            i = loop.vertex_index * 2
                            layer.data[loop.index].uv = (uv[i], uv[i + 1])
                    if self.materials:
                        if rgb not in palette:
                            mat = bpy.data.materials.new("3DMF Color %03d" % (len(palette) + 1))
                            mat.diffuse_color = (*rgb, 1.0)
                            mat.use_nodes = True
                            mat.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (*rgb, 1.0)
                            palette[rgb] = mat
                        mesh.materials.append(palette[rgb])
                successes += 1
                if skipped:
                    self.report({"WARNING"}, "%s: %d unsupported meshes skipped" % (os.path.basename(path), skipped))
            except (OSError, ValueError, struct.error, RuntimeError) as exc:
                self.report({"WARNING"}, "%s: %s" % (os.path.basename(path), exc))
        if not successes:
            self.report({"ERROR"}, "No 3DMF files imported")
            return {"CANCELLED"}
        self.report({"INFO"}, "%d 3DMF file(s) imported" % successes)
        return {"FINISHED"}


def menu_import(self, context):
    self.layout.operator(IMPORT_SCENE_OT_quickdraw_3dmf.bl_idname, text="QuickDraw 3D (.3dmf)")


def register():
    bpy.utils.register_class(IMPORT_SCENE_OT_quickdraw_3dmf)
    bpy.types.TOPBAR_MT_file_import.append(menu_import)


def unregister():
    bpy.types.TOPBAR_MT_file_import.remove(menu_import)
    bpy.utils.unregister_class(IMPORT_SCENE_OT_quickdraw_3dmf)


if __name__ == "__main__":
    register()
