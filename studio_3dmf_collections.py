bl_info = {
    "name": "3DMF Converter — FBX collections",
    "author": "3DMF Converter",
    "version": (0, 4, 0),
    "blender": (4, 2, 0),
    "location": "File > Import > 3DMF Converter FBX (collections)",
    "description": "Import each FBX into a collection named after the file",
    "category": "Import-Export",
}

import bpy
import os
from bpy.props import BoolProperty, CollectionProperty, StringProperty
from bpy_extras.io_utils import ImportHelper


class IMPORT_SCENE_OT_studio_3dmf_fbx(bpy.types.Operator, ImportHelper):
    bl_idname = "import_scene.studio_3dmf_fbx"
    bl_label = "3DMF Converter FBX (collections)"
    bl_options = {"REGISTER", "UNDO"}

    filename_ext = ".fbx"
    filter_glob: StringProperty(default="*.fbx", options={"HIDDEN"})
    files: CollectionProperty(type=bpy.types.OperatorFileListElement, options={"SKIP_SAVE"})
    directory: StringProperty(subtype="DIR_PATH")

    group_collections: BoolProperty(
        name="Create group collections",
        description="Organize 3DMF Converter FBX groups into nested collections",
        default=True,
    )

    def execute(self, context):
        paths = [os.path.join(self.directory, f.name) for f in self.files]
        if not paths:
            paths = [self.filepath]
        if not paths or not all(os.path.isfile(p) for p in paths):
            self.report({"ERROR"}, "Select one or more valid FBX files.")
            return {"CANCELLED"}

        layer = context.view_layer
        previous = layer.active_layer_collection
        successes = 0
        for path in paths:
            name = os.path.splitext(os.path.basename(path))[0]
            collection = bpy.data.collections.new(name)
            context.scene.collection.children.link(collection)
            layer.update()
            target = next(c for c in layer.layer_collection.children if c.collection == collection)
            try:
                layer.active_layer_collection = target
                before = set(bpy.data.objects)
                result = bpy.ops.import_scene.fbx(filepath=path)
                if "FINISHED" not in result:
                    raise RuntimeError("FBX import cancelled")
                if self.group_collections:
                    imported = set(bpy.data.objects) - before
                    groups = {o for o in imported if o.type == "EMPTY" and o.name.startswith(("Group_", "Groupe_"))}
                    collections = {}

                    def group_collection(obj):
                        if obj in collections:
                            return collections[obj]
                        parent = obj.parent
                        while parent and parent not in groups:
                            parent = parent.parent
                        owner = group_collection(parent) if parent else collection
                        child = bpy.data.collections.new(obj.name)
                        owner.children.link(child)
                        collections[obj] = child
                        return child

                    for obj in groups:
                        group_collection(obj)
                    for obj in imported:
                        group = obj if obj in groups else obj.parent
                        while group and group not in groups:
                            group = group.parent
                        if group:
                            dest = group_collection(group)
                            if obj.name not in dest.objects:
                                dest.objects.link(obj)
                            for old in list(obj.users_collection):
                                if old != dest and old == collection:
                                    old.objects.unlink(obj)
                successes += 1
            except Exception as exc:
                if not collection.objects and not collection.children:
                    bpy.data.collections.remove(collection)
                self.report({"WARNING"}, f"{name} : {exc}")
            finally:
                layer.active_layer_collection = previous
        if successes:
            self.report({"INFO"}, f"{successes} collection(s) imported.")
            return {"FINISHED"}
        return {"CANCELLED"}


def menu_import(self, context):
    self.layout.operator(IMPORT_SCENE_OT_studio_3dmf_fbx.bl_idname,
                         text="3DMF Converter FBX (collections)")


def register():
    bpy.utils.register_class(IMPORT_SCENE_OT_studio_3dmf_fbx)
    bpy.types.TOPBAR_MT_file_import.append(menu_import)


def unregister():
    bpy.types.TOPBAR_MT_file_import.remove(menu_import)
    bpy.utils.unregister_class(IMPORT_SCENE_OT_studio_3dmf_fbx)


if __name__ == "__main__":
    register()
