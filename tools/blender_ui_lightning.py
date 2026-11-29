"""Procedural pinned electrical lightning for a horizontal UI border.

Run from Blender's Text Editor with ``Run Script``.  The generated object is
kept in its own collection so re-running replaces only this effect.
"""

import bpy


COLLECTION_NAME = "UI Lightning Generated"
OBJECT_NAME = "UI Electrical Lightning"
EMPTY_NAME = "UI Lightning Flow"
GROUP_NAME = "Pinned Endpoints"
MATERIAL_NAME = "UI Lightning Emission"
SEGMENTS = 96
HALF_WIDTH = 5.0


def remove_previous_effect():
    collection = bpy.data.collections.get(COLLECTION_NAME)
    if collection is not None:
        for obj in list(collection.objects):
            bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.collections.remove(collection)


def clouds_texture(name, noise_scale, depth):
    texture = bpy.data.textures.get(name) or bpy.data.textures.new(name, "CLOUDS")
    texture.noise_scale = noise_scale
    texture.noise_depth = depth
    texture.noise_basis = "IMPROVED_PERLIN"
    return texture


def emission_material():
    material = bpy.data.materials.get(MATERIAL_NAME) or bpy.data.materials.new(MATERIAL_NAME)
    material.use_nodes = True
    material.surface_render_method = "DITHERED"
    nodes = material.node_tree.nodes
    links = material.node_tree.links
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    emission = nodes.new("ShaderNodeEmission")
    emission.inputs["Color"].default_value = (0.02, 0.68, 1.0, 1.0)
    emission.inputs["Strength"].default_value = 18.0
    links.new(emission.outputs[0], output.inputs["Surface"])
    return material


def add_displace(obj, empty, axis, texture, strength):
    modifier = obj.modifiers.new(f"Electrical Flow {axis}", "DISPLACE")
    modifier.texture = texture
    modifier.texture_coords = "OBJECT"
    modifier.texture_coords_object = empty
    modifier.direction = axis
    modifier.strength = strength
    modifier.mid_level = 0.5
    modifier.vertex_group = GROUP_NAME
    modifier.invert_vertex_group = True
    return modifier


remove_previous_effect()

collection = bpy.data.collections.new(COLLECTION_NAME)
bpy.context.scene.collection.children.link(collection)

# 1. A dense horizontal X-axis line, with a real edge between every pair of
# vertices so Subdivision Surface and Skin can operate on it.
vertices = [
    ((index / SEGMENTS) * (HALF_WIDTH * 2.0) - HALF_WIDTH, 0.0, 0.0)
    for index in range(SEGMENTS + 1)
]
edges = [(index, index + 1) for index in range(SEGMENTS)]
mesh = bpy.data.meshes.new(f"{OBJECT_NAME} Mesh")
mesh.from_pydata(vertices, edges, [])
mesh.update()
lightning = bpy.data.objects.new(OBJECT_NAME, mesh)
collection.objects.link(lightning)

# 2. Pin both extremes. Every Displace modifier inverts this group, leaving
# the two endpoints perfectly fixed while all interior vertices crackle.
pinned = lightning.vertex_groups.new(name=GROUP_NAME)
pinned.add([0, SEGMENTS], 1.0, "REPLACE")

# 3. Smooth the base line before it is displaced.
subdivision = lightning.modifiers.new("Lightning Subdivision", "SUBSURF")
subdivision.subdivision_type = "CATMULL_CLARK"
subdivision.levels = 2
subdivision.render_levels = 2

# 4. Object-space texture origin. Its animated movement makes the clouds flow
# through the stationary end points instead of moving the border itself.
empty = bpy.data.objects.new(EMPTY_NAME, None)
empty.empty_display_type = "PLAIN_AXES"
empty.empty_display_size = 0.35
collection.objects.link(empty)

# 5. Three independent procedural Clouds displacement passes.
add_displace(
    lightning,
    empty,
    "X",
    clouds_texture("UI Lightning Clouds X", 0.42, 2),
    0.025,
)
add_displace(
    lightning,
    empty,
    "Y",
    clouds_texture("UI Lightning Clouds Y", 0.22, 2),
    0.26,
)
add_displace(
    lightning,
    empty,
    "Z",
    clouds_texture("UI Lightning Clouds Z", 0.30, 1),
    0.045,
)

# 6. Give the line a very fine physical surface.
skin = lightning.modifiers.new("Lightning Skin", "SKIN")
bpy.context.view_layer.update()
skin_layer = mesh.skin_vertices[0]
for skin_vertex in skin_layer.data:
    skin_vertex.radius = (0.008, 0.008)
skin_layer.data[0].use_root = True

# 7. High-energy cyan emission.
lightning.data.materials.append(emission_material())

# 8. Moving all three texture coordinates produces a non-looping, continuously
# changing crackle. Blender drivers use expressions without the UI's leading #.
for axis, speed in enumerate((0.05, 0.031, 0.017)):
    driver = empty.driver_add("location", axis).driver
    driver.expression = f"frame * {speed}"

lightning["ui_border_effect"] = True
lightning["endpoint_vertex_group"] = GROUP_NAME
bpy.context.view_layer.objects.active = lightning
lightning.select_set(True)

print(f"Created {OBJECT_NAME}: {SEGMENTS + 1} pinned lightning vertices")
