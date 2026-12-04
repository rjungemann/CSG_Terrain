# This is how you make plugins, take a look at
# https://docs.godotengine.org/en/stable/tutorials/plugins/editor/making_plugins.html
@tool
extends EditorPlugin

# CSGTerrain registers itself through class_name and @icon in csg_terrain.gd.
# Also adding it with add_custom_type would list it twice in the "Add Node" dialog.
