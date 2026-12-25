# Layout files

`.glidelayout` is JSON (type `app.glide.layout`) holding one layout: name, app identifier, top buttons, three edges, geometry, shapes and their actions, and `schemaVersion`. Shape points are normalized and rounded to four decimals. Device identifiers, permission state and bookmarks are never written.

Import is treated as untrusted: size, nesting, counts, numbers and text lengths are capped, newer versions are refused, unknown actions are kept but do nothing, and typed text, files, links and Shortcuts must be reviewed before adding. Nothing in a file runs on import. The rules are in `LayoutValidator` (`Sources/PadCore/Storage.swift`).
