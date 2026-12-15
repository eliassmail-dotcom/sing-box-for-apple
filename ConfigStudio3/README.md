# CS3 Configuration First — foundation, not a released client

The editable version 3 document owns its complete graph, sources and explicit dynamic bindings. The compiler does not call buildProfile, import a service preset or insert defaults. The old compiler is used only as a migration/reference oracle in tests. No change to existing installed profiles.

- Empty document: no rules, endpoints, nodes or DNS inserted.
- Graph import: complete JSON document, preserve unknown properties, ordering, false/zero/null; validate references and core before activation.
- Sources: stable opaque IDs; snapshots (normalized nodes, stable row IDs and classification metadata) are supplied privately by callers.
- Bindings: explicit selector predicates, stable output prefix, shallow user-defined overrides, required/optional selection. Markers in arrays expand nodes, their tags or hostnames. No implicit routing policy.
- Compile is pure; candidate validation is required before external persistence. Client must implement transactional persistence and rollback, private storage and conflict handling.
- example.json is a neutral illustrative template, NOT xv.Standard. The B111 integration test migrates the real generated graph for a synthetic provider fixture, proves graph equality, and removes an actual rule set without regeneration. This is snapshot migration only, not a portable dynamic xv.Standard template.

## Remaining release-blocking acceptance
1. Extract the full legacy xv.Standard as declarative, source-independent template, including dynamic membership, fallback aliases, all SRS/DNS/route/transport, corporate and LocalDev; compare legacy and CS3 output across existing fixtures and both platforms.
2. Connect existing private source/catalog identity and refresh to bindings; cover rotation, fallback pairs, conflict, failed refresh.
3. Build native iOS and Windows editor workflows: New empty / From template, subject editors with add/delete/reorder, save, apply, reset, import/export. Both use the same portable compiler.
4. Migrate existing source/overrides losslessly; retain previous profile and runtime on failure. No implicit service regeneration.
5. Native functional and parity gates, signed Windows candidate, iOS tests + IPA + personal sign + OTA latest.json verification. Do not mark the epic complete or publish until these pass.
