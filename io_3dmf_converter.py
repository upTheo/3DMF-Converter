"""Import supported QuickDraw 3D Metafiles directly into Blender.

The binary reader follows this project's Swift reader. No external executable
or intermediate OBJ/FBX is required.
"""
bl_info = {
    "name": "3DMF Importer",
    "author": "3DMF Converter",
    "version": (1, 4, 0),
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
        normals = None
        color = None
        for tag, a, b in siblings:
            # Vertex AttributeArray, type 3 is the QuickDraw 3D normal.
            if tag == b"atar" and b - a == 20 + np * 12:
                if self.uint(a) == 1 and self.uint(a + 8) == 3:
                    values = self.floats(a + 20, np * 3)
                    if _finite(values):
                        normals = values
            if tag == b"atar" and b - a == 20 + np * 8:
                if self.uint(a) == 1 and self.uint(a + 8) in (1, 2):
                    values = self.floats(a + 20, np * 2)
                    if _finite(values):
                        uv = values
            if tag == b"cntr" and color is None:
                color = self.color(self.chunks(a, b))
        self.meshes.append((points, indices, uv, color or (0.8, 0.8, 0.8), tuple(path), normals))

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
            normals = None
            for attr in re.finditer(r"\bAttributeArray\s*\(([^()]*)\)", following):
                vals = attr.group(1).split()
                if len(vals) == 5 + np * 3 and vals[0] == "1" and vals[2] == "3":
                    coords = list(map(float, vals[5:]))
                    if _finite(coords):
                        normals = coords
                if len(vals) == 5 + np * 2 and vals[0] == "1" and vals[2] in ("1", "2"):
                    coords = list(map(float, vals[5:]))
                    if _finite(coords):
                        uv = coords
            meshes.append((points, indices, uv, rgb, (), normals))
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


import json
import bpy
from bpy.props import BoolProperty, CollectionProperty, EnumProperty, FloatProperty, StringProperty
from bpy_extras.io_utils import ImportHelper, axis_conversion
from mathutils import Vector


AXES = [(axis, axis, "") for axis in ("X", "Y", "Z", "-X", "-Y", "-Z")]
UNIT_METERS = {"RAW": None, "M": 1.0, "CM": 0.01, "MM": 0.001,
               "FT": 0.3048, "IN": 0.0254}


class IMPORT_SCENE_OT_quickdraw_3dmf(bpy.types.Operator, ImportHelper):
    bl_idname = "import_scene.quickdraw_3dmf"
    bl_label = "Import QuickDraw 3D"
    filename_ext = ".3dmf"
    filter_glob: StringProperty(default="*.3dmf;*.3DMF", options={"HIDDEN"})
    files: CollectionProperty(type=bpy.types.OperatorFileListElement, options={"SKIP_SAVE"})
    directory: StringProperty(subtype="DIR_PATH")

    def execute(self, context):
        paths = [os.path.join(self.directory, item.name) for item in self.files]
        if not paths or not self.directory:
            paths = [self.filepath] if self.filepath else []
        if not paths or not all(os.path.isfile(p) and p.lower().endswith(".3dmf") for p in paths):
            self.report({"ERROR"}, "Select one or more 3DMF files")
            return {"CANCELLED"}
        bpy.ops.import_scene.quickdraw_3dmf_options(
            "INVOKE_DEFAULT", paths_json=json.dumps(paths))
        return {"FINISHED"}


def set_shading(mesh, mode, angle):
    if mode == "FLAT":
        return
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    if mode == "ANGLE":
        adjacent = {}
        for polygon in mesh.polygons:
            for key in polygon.edge_keys:
                adjacent.setdefault(tuple(sorted(key)), []).append(polygon.normal.copy())
        limit = math.cos(angle)
        for edge in mesh.edges:
            normals = adjacent.get(tuple(sorted(edge.vertices)), ())
            if len(normals) != 2 or normals[0].dot(normals[1]) < limit:
                edge.use_edge_sharp = True
    mesh.update()


def join_imported_meshes(context, objects, name):
    """Join newly imported identity-transform meshes without welding vertices."""
    if len(objects) < 2:
        return
    view_layer = context.view_layer
    view_layer.update()
    previous = list(context.selected_objects)
    previous_active = view_layer.objects.active
    mesh_data = [obj.data for obj in objects]
    try:
        for obj in previous:
            obj.select_set(False)
        for obj in objects:
            obj.select_set(True)
        active = objects[0]
        view_layer.objects.active = active
        result = bpy.ops.object.join()
        if "FINISHED" not in result:
            raise RuntimeError("Could not join imported meshes")
        active.name = name
        active.data.name = name
    finally:
        for obj in list(context.selected_objects):
            obj.select_set(False)
        for obj in previous:
            if obj.name in bpy.data.objects:
                obj.select_set(True)
        if previous_active and previous_active.name in bpy.data.objects:
            view_layer.objects.active = previous_active
        for mesh in mesh_data:
            if mesh.users == 0:
                bpy.data.meshes.remove(mesh)


class IMPORT_SCENE_OT_quickdraw_3dmf_options(bpy.types.Operator):
    bl_idname = "import_scene.quickdraw_3dmf_options"
    bl_label = "3DMF Import Options"
    bl_options = {"REGISTER", "UNDO"}
    paths_json: StringProperty(options={"HIDDEN", "SKIP_SAVE"})
    physical_value: FloatProperty(name="Unit Value",
                                  description="Length represented by one source unit",
                                  default=1.0, min=0.000001)
    physical_unit: EnumProperty(name="Length Unit", description="Unit used for the conversion",
                                items=[
        ("BU", "Blender Units (Scene)", "Use Blender coordinate units directly"),
        ("M", "Meters", ""), ("CM", "Centimeters", ""), ("MM", "Millimeters", ""),
        ("FT", "Feet", ""), ("IN", "Inches", ""),
    ], default="BU")
    forward: EnumProperty(name="Source Forward Axis",
                          description="Direction considered forward in the source; maps to Blender -Y",
                          items=AXES, default="-Z")
    up: EnumProperty(name="Source Up Axis",
                     description="Direction considered upward in the source; maps to Blender +Z",
                     items=AXES, default="Y")
    mesh_mode: EnumProperty(name="Mesh Organization", description="Choose how imported meshes are organized",
                            items=[
        ("SEPARATE", "Keep Separate", "Create one object per source mesh"),
        ("GROUP", "Join by Group", "Join meshes within each group, keeping group collections"),
        ("FILE", "Join per File", "Create one mesh object per file; group structure is flattened"),
    ], default="SEPARATE")
    root_control: BoolProperty(name="Create Root Empty", default=True,
                              description="Create a selectable Empty to move, rotate and scale the entire imported model")
    groups: BoolProperty(name="Keep Groups", default=True,
                         description="Create collections for binary group nesting")
    materials: BoolProperty(name="Keep Materials", default=True,
                            description="Create materials from supported diffuse colors")
    uvs: BoolProperty(name="Keep UVs", default=True)
    normals: BoolProperty(name="Keep Normals", default=True,
                          description="Use source vertex normals when available")
    shading: EnumProperty(name="Fallback shading", items=[
        ("FLAT", "Flat", "Keep each triangle flat"),
        ("ANGLE", "Smooth by angle", "Smooth adjacent faces below the sharp angle"),
        ("SMOOTH", "Smooth", "Smooth all faces"),
    ], default="ANGLE")
    sharp_angle: FloatProperty(name="Sharp angle", subtype="ANGLE",
                               default=math.radians(30), min=0, max=math.pi)

    def invoke(self, context, event):
        return context.window_manager.invoke_props_dialog(self, width=440)

    def draw(self, context):
        layout = self.layout
        box = layout.box()
        box.label(text="Unit Conversion")
        row = box.row(align=True)
        row.label(text="1 source unit =")
        row.prop(self, "physical_value", text="")
        row.prop(self, "physical_unit", text="")
        box = layout.box()
        box.label(text="Orientation")
        box.prop(self, "up")
        box.prop(self, "forward")
        box.label(text="Up → Blender +Z, Forward → Blender -Y")
        if self.forward[-1] == self.up[-1]:
            box.label(text="Choose different axes.", icon="ERROR")
        box = layout.box()
        box.label(text="Geometry and attributes")
        box.prop(self, "mesh_mode")
        if self.mesh_mode == "FILE":
            box.label(text="Joins all meshes; groups are flattened.")
        elif self.mesh_mode == "GROUP":
            box.label(text="Joins within each group. Enable Keep Groups.")
        for prop in ("root_control", "groups", "materials", "uvs", "normals"):
            row = box.row()
            if prop == "groups" and self.mesh_mode == "FILE":
                row.enabled = False
            row.prop(self, prop)
        box.prop(self, "shading")
        if self.shading == "ANGLE":
            box.prop(self, "sharp_angle")
        box.label(text="Fallback shading applies when normals are absent.")

    def execute(self, context):
        try:
            paths = json.loads(self.paths_json)
            if not isinstance(paths, list) or not paths:
                raise ValueError("No 3DMF files selected")
            if self.mesh_mode != "SEPARATE" and context.mode != "OBJECT":
                raise ValueError("Switch to Object Mode before joining meshes")
            if self.forward[-1] == self.up[-1]:
                raise ValueError("Source forward and up must use different axes")
            rotation = axis_conversion(from_forward=self.forward, from_up=self.up,
                                       to_forward="-Y", to_up="Z").to_3x3()
            if self.physical_unit == "BU":
                factor = self.physical_value
            else:
                meters = self.physical_value * UNIT_METERS[self.physical_unit]
                factor = meters / context.scene.unit_settings.scale_length
        except (ValueError, TypeError, KeyError, ZeroDivisionError) as exc:
            self.report({"ERROR"}, str(exc))
            return {"CANCELLED"}

        successes = 0
        roots = []
        for path in paths:
            try:
                with open(path, "rb") as stream:
                    meshes, skipped = read_3dmf(stream.read())
                name = os.path.splitext(os.path.basename(path))[0]
                collection = bpy.data.collections.new(name)
                context.scene.collection.children.link(collection)
                root = None
                if self.root_control:
                    root = bpy.data.objects.new(name + " Root", None)
                    collection.objects.link(root)
                    root.empty_display_type = "PLAIN_AXES"
                    roots.append(root)
                collections = {(): collection}
                palette = {}
                join_buckets = {}
                low = [float("inf")] * 3
                high = [float("-inf")] * 3
                out_low = [float("inf")] * 3
                out_high = [float("-inf")] * 3
                for number, (points, indices, uv, rgb, group, normals) in enumerate(meshes, 1):
                    owner = collection
                    if self.groups and self.mesh_mode != "FILE":
                        for depth in range(1, len(group) + 1):
                            key = group[:depth]
                            if key not in collections:
                                collections[key] = bpy.data.collections.new(key[-1])
                                owner.children.link(collections[key])
                            owner = collections[key]
                    verts = []
                    for i in range(0, len(points), 3):
                        raw = points[i:i + 3]
                        coord = rotation @ Vector(raw) * factor
                        verts.append(tuple(coord))
                        for axis in range(3):
                            low[axis] = min(low[axis], raw[axis])
                            high[axis] = max(high[axis], raw[axis])
                            out_low[axis] = min(out_low[axis], coord[axis])
                            out_high[axis] = max(out_high[axis], coord[axis])
                    faces = [tuple(indices[i:i + 3]) for i in range(0, len(indices), 3)]
                    mesh = bpy.data.meshes.new("Mesh_%03d" % number)
                    mesh.from_pydata(verts, [], faces)
                    mesh.update()
                    if self.normals and normals and any(normals):
                        for polygon in mesh.polygons:
                            polygon.use_smooth = True
                        vectors = []
                        for i in range(0, len(normals), 3):
                            normal = rotation @ Vector(normals[i:i + 3])
                            vectors.append(tuple(normal.normalized()) if normal.length_squared else (0, 0, 0))
                        mesh.normals_split_custom_set_from_vertices(vectors)
                    else:
                        set_shading(mesh, self.shading, self.sharp_angle)
                    obj = bpy.data.objects.new(mesh.name, mesh)
                    owner.objects.link(obj)
                    if root:
                        obj.parent = root
                    if self.mesh_mode != "SEPARATE":
                        join_buckets.setdefault(owner.name, []).append(obj)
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
                for owner_name, objects in join_buckets.items():
                    join_name = name if self.mesh_mode == "FILE" else owner_name + " Mesh"
                    join_imported_meshes(context, objects, join_name)
                if all(math.isfinite(v) for v in low + high):
                    source_size = [high[i] - low[i] for i in range(3)]
                    imported_size = [out_high[i] - out_low[i] for i in range(3)]
                    collection["3DMF source size XYZ"] = source_size
                    collection["Imported size XYZ (BU)"] = imported_size
                    if root:
                        root["3DMF source size XYZ"] = source_size
                        root["Imported size XYZ (BU)"] = imported_size
                        root.empty_display_size = max(math.sqrt(sum(v*v for v in imported_size)) * 0.05, 0.001)
                successes += 1
                if skipped:
                    self.report({"WARNING"}, "%s: %d unsupported meshes skipped" % (name, skipped))
            except (OSError, ValueError, struct.error, RuntimeError) as exc:
                self.report({"WARNING"}, "%s: %s" % (os.path.basename(path), exc))
        if not successes:
            self.report({"ERROR"}, "No 3DMF files imported")
            return {"CANCELLED"}
        if roots:
            for obj in context.selected_objects:
                obj.select_set(False)
            for root in roots:
                root.select_set(True)
            context.view_layer.objects.active = roots[-1]
        self.report({"INFO"}, "%d 3DMF file(s) imported" % successes)
        return {"FINISHED"}


def menu_import(self, context):
    self.layout.operator(IMPORT_SCENE_OT_quickdraw_3dmf.bl_idname, text="QuickDraw 3D (.3dmf)")


def register():
    bpy.utils.register_class(IMPORT_SCENE_OT_quickdraw_3dmf_options)
    bpy.utils.register_class(IMPORT_SCENE_OT_quickdraw_3dmf)
    bpy.types.TOPBAR_MT_file_import.append(menu_import)


def unregister():
    bpy.types.TOPBAR_MT_file_import.remove(menu_import)
    bpy.utils.unregister_class(IMPORT_SCENE_OT_quickdraw_3dmf)
    bpy.utils.unregister_class(IMPORT_SCENE_OT_quickdraw_3dmf_options)


if __name__ == "__main__":
    register()
