Result and statistics from a Gaussian submission. Check `ok` and `message` first. `draw_view` identifies the draw pass, `count` is the submitted splat count (or preview point count), `dispatches` counts compute work, and `gpu_bytes` reports native GPU allocation. `max_pixel_radius` reports the footprint bound.

Zero dispatches can mean reuse of a valid projection/sort cache; it does not mean the draw was skipped. Scene contexts also provide retained/culled node counts. See [man.GaussianSplatting].
