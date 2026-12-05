# Deferred goals

These are constraints on current interfaces, not prerequisites for migrating Fairlanes and Vectorburn.

- Artwork: optional XCF/KRA layer extraction; independently versioned files in each asset directory; names identify layers, Ruby owns transformation recipes; canonical masks and provenance; never force consolidation into a single binary document.
- Workbench: optional Linux application with asset tree, editor adapters for GIMP/Krita, inotify invalidation (including atomic saves), dependency-aware builds, live previews, diagnostics. External editors first; X11/Wayland embedding only if warranted. No GUI dependency in the cooker.
- Release storage: immutable content-addressed chunks, append-only within a versioned storage generation, manifest-based logical replacement, periodic transactional compaction. Development full repacks remain supported.
- Residency: asset-set dependency closures, independent CPU/GPU lifetimes, leases, prefetch and event-driven publication; independently loadable atlas pages. Embedded and external storage must share resource interfaces.
- Packaging and loading: external asset bundles and independently deployable asset packs can carry the same cooked bytes. Memory-mapped backing can supply spans with a retained mapping owner. Per-level asset loading can use existing asset-set closures. Chunked loading and streaming may give readers access to the same canonical artifacts as they become available.
- Additional interchange: glTF/USD and GPU-native texture formats only when a consumer needs them.

Current priority: working shared compilation, CMake integration, output parity, migration of both games, deletion of duplicate implementations. Linux build host; Linux/Android runtime; GitLab CI only.
