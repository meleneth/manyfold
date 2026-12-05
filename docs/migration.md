# Consumer migration

Do not delete working consumer implementations until parity has been demonstrated.

1. Pin Manyfold to a commit via FetchContent/CPM.
2. Replace the mesh reader with Manyfold::MeshCompiler and animation DSL with Manyfold::Animation. Keep consumer semantic extensions and coverage tests local.
3. Replace rig serialization with Manyfold::RigWriter.generate_rigs(rigs, clips, signature: 'fairlanes_rigs'). Compare generated text against baseline.
4. Cook the archive using manyfold_add_animation_archive. Compare bytes with the existing native compiler, using the same Ozz version.
5. Cook textures using manyfold_add_atlas, namespace fl::mobile::battlefield_atlas and NO_DILATE_PREFIX effects/. Compare PNG bytes and generated region metadata (ignoring the generated comment).
6. Embed with manyfold_embed or use the cooked files directly. Keep generated header filenames stable where needed by the consumer.
7. Run existing tests and desktop/Android visual checks before deleting duplicated code.

Vectorburn should use the generic library without Fairlanes compatibility names or effect-directory policy. The unified graph cooker and typed C++ registry remain subsequent work. Neither game needs a workbench or release packer to migrate.
