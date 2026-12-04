shader_type spatial;

uniform float wall_underlay = 2.0;
// Higher values make the transitions between the three triplanar projections sharper.
uniform float triplanar_sharpness: hint_range(1.0, 32.0) = 8.0;

group_uniforms ground;
uniform vec2 ground_scale = vec2(0.01, 0.01);
uniform vec4 ground_color: source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D ground_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_normal_map : hint_normal, filter_linear_mipmap_anisotropic;
uniform float ground_normal_strenght = 1.0;
uniform sampler2D ground_rough_map;
uniform float ground_roughness = 1.0;
group_uniforms;

group_uniforms Walls;
uniform vec2 wall_scale = vec2(0.01, 0.01);
uniform vec4 wall_color: source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D wall_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D wall_normal_map : hint_normal, filter_linear_mipmap_anisotropic;
uniform float wall_normal_strenght = 1.0;
uniform sampler2D wall_rough_map;
uniform float wall_roughness = 1.0;
group_uniforms;

group_uniforms Path;
uniform vec2 path_scale = vec2(0.1, 0.1);
uniform vec4 path_color: source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D path_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D path_normal_map : hint_normal, filter_linear_mipmap_anisotropic;
uniform float path_normal_strenght = 1.0;
uniform sampler2D path_rough_map;
uniform float path_roughness = 1.0;
uniform sampler2D path_mask: hint_default_black, filter_linear;
group_uniforms;

varying vec3 pos_vertex;

// Weights of the zy, xz and xy projections. Blending them avoids the hard seams of picking one.
vec3 triplanar_weights(vec3 normal) {
	vec3 weights = pow(abs(normal), vec3(triplanar_sharpness));
	return weights / (weights.x + weights.y + weights.z);
}

// Triplanar map, projecting on the zy, xz and xy planes. A macro because every sampler passed
// to the same shader function must share hints, and albedo and roughness maps don't.
#define TRIPLANAR(tex, pos, scale, weights) (texture(tex, (pos).zy * (scale)) * (weights).x + texture(tex, (pos).xz * (scale)) * (weights).y + texture(tex, (pos).xy * (scale)) * (weights).z)

// Triplanar normal map with UDN blend, returning a world space normal.
// https://bgolus.medium.com/normal-mapping-for-a-triplanar-shader-10bf39dca05a
// Like NORMAL_MAP, only x and y are read, and the strength scales them as NORMAL_MAP_DEPTH would.
vec3 triplanar_normal(sampler2D tex, vec3 pos, vec2 scale, vec3 weights, vec3 normal, float strength) {
	vec2 tangent_x = (texture(tex, pos.zy * scale).rg * 2.0 - 1.0) * strength;
	vec2 tangent_y = (texture(tex, pos.xz * scale).rg * 2.0 - 1.0) * strength;
	vec2 tangent_z = (texture(tex, pos.xy * scale).rg * 2.0 - 1.0) * strength;

	vec3 world_x = vec3(normal.x, tangent_x.y + normal.y, tangent_x.x + normal.z);
	vec3 world_y = vec3(tangent_y.x + normal.x, normal.y, tangent_y.y + normal.z);
	vec3 world_z = vec3(tangent_z.x + normal.x, tangent_z.y + normal.y, normal.z);
	return normalize(world_x * weights.x + world_y * weights.y + world_z * weights.z);
}

void vertex() {
	// Triplanar map from mohsen zare youtube: https://www.youtube.com/watch?v=YwnVl2YHXBc
	pos_vertex = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// World space normal, so rotated terrains still put walls on steep slopes.
	vec3 world_normal = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 weights = triplanar_weights(world_normal);

	// Blend values between textures.
	float wall_blend = clamp(mix(wall_underlay, 0.0, world_normal.y), 0.0, 1.0);
	float ground_blend = 1.0 - wall_blend;

	// Walls and bottom of the closing cube have negative UVs and are never painted.
	float path_blend = UV.x < 0.0 ? 0.0 : texture(path_mask, UV).r;

	// Albedo color.
	vec3 ground_albedo_color = ground_color.rgb * TRIPLANAR(ground_albedo, pos_vertex, ground_scale, weights).rgb;
	vec3 wall_albedo_color = wall_color.rgb * TRIPLANAR(wall_albedo, pos_vertex, wall_scale, weights).rgb;
	vec3 albedo = ground_albedo_color * ground_blend + wall_albedo_color * wall_blend;

	vec3 path_albedo_color = path_color.rgb * TRIPLANAR(path_albedo, pos_vertex, path_scale, weights).rgb;

	ALBEDO = mix(albedo, path_albedo_color, path_blend);

	// Normal Map.
	vec3 ground_normal = triplanar_normal(ground_normal_map, pos_vertex, ground_scale, weights, world_normal, ground_normal_strenght);
	vec3 wall_normal = triplanar_normal(wall_normal_map, pos_vertex, wall_scale, weights, world_normal, wall_normal_strenght);
	vec3 normal_map = ground_normal * ground_blend + wall_normal * wall_blend;

	vec3 path_normal = triplanar_normal(path_normal_map, pos_vertex, path_scale, weights, world_normal, path_normal_strenght);

	vec3 blended_normal = normalize(mix(normal_map, path_normal, path_blend));
	NORMAL = normalize((VIEW_MATRIX * vec4(blended_normal, 0.0)).xyz);

	// Roughness.
	float ground_rough = ground_roughness * TRIPLANAR(ground_rough_map, pos_vertex, ground_scale, weights).r;
	float wall_rough = wall_roughness * TRIPLANAR(wall_rough_map, pos_vertex, wall_scale, weights).r;
	float roughness = ground_rough * ground_blend + wall_rough * wall_blend;

	float path_rough = path_roughness * TRIPLANAR(path_rough_map, pos_vertex, path_scale, weights).r;

	ROUGHNESS = mix(roughness, path_rough, path_blend);
}
