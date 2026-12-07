Retained scene Gaussian renderer state. Create it with [CreateSceneGaussianSplatRenderContextFromAssets] or [CreateSceneGaussianSplatRenderContextFromFile], reuse it for one camera/rendering consumer, then destroy it before render shutdown.

| Field | Meaning |
|---|---|
| `mode` | `GSDM_Native` by default; `GSDM_Points` explicitly selects the debugging preview |
| `frustum_culling` | Conservative whole-node rejection, enabled by default |
| `scene_fog` | Read fog from the scene environment, enabled by default |
| `preview_max_points`, `point_size` | Preview upper budget per shared asset (30000), radius in drawable pixels (2) |
| `settings` | Native submission limits/settings |
| `candidate_nodes`, `retained_nodes`, `culled_nodes` | Counts from the last submission |
| `retained_splats` | Source splats in retained instances, including repeated shared assets |
| `main_point_light_name` | Last selected highest-priority enabled point light, or empty |
| `result` | Last [GaussianSplatSubmitResult] |

`scene_point_light` (true) and `point_light_strength` (1) remain available for programmatic compatibility. Studio uses their defaults and controls lighting through the scene light. `HG_GSPLAT_POINT_LIGHT` in the shader can compile the lighting code out entirely. See [man.GaussianSplatting] for AAA behavior and limits.

In Lua/Python, nested `settings` is returned by value: edit a local copy and assign it back to the context.
