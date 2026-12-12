# CS 2.0 / 2.1 — correction of B109 against the approved design
12.12.2026 • Review candidate, NOT a new product concept or a released build.
Normative baselines: [CS2 scope](../docs/config-studio-2.0.md), [CS2.1 settings-first](CS21-SETTINGS-FIRST.md). Baseline app commit 28db766ff68ec7ce1a462d61d8d87b17957ab332; accepted B109 core-repo run 48903501583. Do not assign build number until current delivery state is established.

## 1. Findings and decisions
| Existing requirement | B109 source finding | Required correction |
|---|---|---|
| Normal populated settings | ConfigStudioView → StudioEffectiveProfileView → StudioEffectiveGraphEditor → recursive StudioGraphValueEditor | Primary profile-bound semantic screens; recursive editor only Expert |
| One owner per setting | CS01SubscriptionView exposes effective graph, original and additional policies, extra DNS/rule sets, generator; LXRuntimeSettingsView and legacy fast settings also accessible | Unify effective settings projection, ownership registry and one edit session; hide duplicate write paths only after migration verified |
| Stable rule IDs | LXEffectiveGraph replaces untagged rule arrays as units; compiler creates base IDs from indices | Persist identities outside emitted JSON; generator stable rule keys + conservative imported-rule identity reconciliation; no positional retargeting |
| Ordinary service policies | CS2ServicePolicy/CS2AddressGroup already exist but additional policies only; separate Google preset flags | Project existing rules and user-added policies into same editor; no duplicate insertion to change existing rule; preserve mode-specific exceptions |
| Lossless | Graph editor preserves original JSON, tagged arrays and unknown fields; validates core and attempts rollback | Keep lossless roundtrip as invariant; avoid rebuilding from reduced view models |
| Shared semantics | CS2 compiler modules, existing JS generator; platform parity not established in audit | Shared contract/fixtures, existing compiler and adapters; no three new compilers |
| Release | B109 delivery succeeded technically, UX failed | Product acceptance required separately; no partial release labelled complete |

## 2. Existing data model — preserve, do not replace
```mermaid
erDiagram
  SOURCE ||--o{ PROVIDER_PROFILE : imports
  PROVIDER_PROFILE ||--o{ OCCURRENCE : contains
  CONNECTION ||--o{ OCCURRENCE : referenced_by
  LOGICAL_NODE ||--o{ CONNECTION : aggregates
  CS2_TEMPLATE ||--o{ CS2_SERVICE_POLICY : defines
  CS2_TEMPLATE ||--o{ CS2_ADDRESS_GROUP : defines
  CS2_ADDRESS_GROUP ||--o{ CS2_ADDRESS_CONDITION : contains
  CS2_ADDRESS_GROUP o|--o{ CS2_SERVICE_POLICY : matches
  CS2_TOPOLOGY ||--o{ CS2_GROUP : contains
  CS2_TOPOLOGY ||--o{ CS2_STRATEGY : contains
  CS2_TOPOLOGY ||--o{ CS2_CHAIN : contains
  CS2_GROUP ||--o{ CS2_STRATEGY : selects_from
  CS2_CHAIN ||--o{ CS2_HOP : contains
  CS2_GROUP ||--o{ CS2_HOP : uses
  CS2_RESOURCES ||--o{ CS2_RULE_SET : contains
  CS2_RESOURCES ||--o{ CS2_DNS_SERVER : contains
  CS2_RESOURCES ||--o{ CS2_DNS_SCHEME : contains
  CS2_DNS_SCHEME o|--o{ CS2_SERVICE_POLICY : resolves
```
Conceptual relations, not a physical database schema. Existing concrete Swift types: CS01SourceDescriptor, CS01StoredProfile, CS01Record (occurrence), CS01Connection, CS01LogicalNode, CS2Template, CS2ServicePolicy, CS2AddressGroup/Condition, CS2Topology/Group/Strategy/Chain/Hop, CS2Resources/RuleSet/DNSServer/DNSScheme. CS2Reference is a typed kind/id reference; groups also include dynamic filters and references. Existing outbound/DNS tags remain compatibility bindings; stable UUIDs are authoritative for new semantic entities. CS01Policy and LXOverridesStore are existing persistence owners, not new independent stores. Inspect CS01Catalog.swift and CS01Settings.swift. Keep W/R/G/T classification, Base/Основные, provenance, fingerprints, manual assignments, archives, dedup and explicit exclusion reasons.

Required extension to existing models (review decisions, not claimed implementation):
- Per-profile rule identity registry: profile UUID or existing stable profile ID, layer, durable generator key or imported identity, rule UUID, previous canonical fingerprint, provenance, optional confirmed alias, ordering anchors. Imported ambiguous duplicate, rename or replacement => conflict, never guess. Same rule can have multiple condition variants; keep their IDs. Generated rule IDs originate at generator construction, not inferred from index or label. No synthetic tags injected into core rule objects. Exact existing raw object + ordered position retained as lossless binding.
- A traffic group is a presentation/semantic grouping of one or more rule UUIDs plus optional address-group references. Do not equate group with a single executable rule, or merge nonadjacent or differently conditioned rules. Derived groups show mixed route/DNS when variants differ. A single user-created CS2ServicePolicy may compile to several route/DNS items; record provenance of each.
- Match expression is typed tree: AND/OR/NOT and leaf fields. Preserve sing-box's actual default-rule matching semantics, type and order; do not normalize unknown predicates destructively. Address groups and rule sets reusable by UUID; tag mapping retained. Unsupported action or field remains visible as expert-only, not silently dropped.
- Route action: typed route(target reference), reject(options), or supported nonterminal action; final route separately. DNS action: separate ordered evaluate/respond/route graph; scheme projection must roundtrip. Rule set definition is separate from route binding. Enable/disable is an explicit persisted operation; system-locked actions cannot be silently disabled. 
- Semantic edits address UUID/field with expected original value, not entire route/dns arrays. Ordering operations use stable anchors. Same-field conflicting changes require review; unrelated changes merge; removal of target blocks candidate; no automatic direct fallback. Raw expert edits use existing sparse LXEffectiveGraph with explicit ownership: if same semantic object edited, reconcile or reject before commit. No double writers.
- Existing profile settings owner (local CS01 policy / remote LXOverridesStore) chosen by profile provenance. Source/template baseline immutable for a revision; effective = one ordered compiler/override pipeline; running observed independently. Migration retains old edits (including graphEdits) as lossless legacy overrides until safely normalized. Never clear old values as migration shortcut.

```mermaid
flowchart TD
  S[Last accepted source / template + catalog] --> N[Normalize losslessly + bind identities]
  N --> M[Profile semantic projection]
  M --> U[One profile edit session]
  U --> P[Existing CS2 compiler + explicit overrides]
  N --> P
  P --> V[Reference + conflict + core validation]
  V --> D[Preview / diff]
  D --> A[Transactional persist / apply]
  A --> R[Observed running state]
  A -->|Failure| L[Restore prior accepted state]
```
Opening UI never fetches a subscription. Refresh validates new baseline and rebases before promotion. Old valid source/effective/running retained on failure. Preserve remote/local, credentials in protected storage, no logging secrets.

## 3. Screen map and wireframes
iOS native SwiftUI, Windows equivalent dense split layout. Examples are illustrative names, not defaults to overwrite actual profile. All first-level settings show actual stored values. Search returns semantic object, not raw JSON key. Each setting has one normal editing path; source management and raw JSON advanced. One persistent profile context and draft revision across sections; Back keeps valid draft, Cancel rolls back current screen; global Apply validates, previews semantic diff, applies atomically. No apply/restart on every tap. Show pending, saved and running states separately.

```text
╭─ Настройки · выбранный профиль ─────────╮
│ Маршрутизация     18 правил      ›     │
│ DNS               4 схемы        ›     │
│ Узлы              31 доступен    ›     │
│ Группы и стратегии                ›     │
│ Цепочки           2              ›     │
│ Сети              Corp · Tailscale ›   │
│ Подключение       LX · TUN        ›     │
│ Наборы правил     12             ›     │
│ Источники и шаблоны               ›     │
│ Эксперт: JSON / состояние ядра     ›     │
│ [Отменить]             [Применить 3]   │
╰────────────────────────────────────────╯

╭─ Маршрутизация ────────── +  поиск  ≡ ─╮
│ Порядок исполнения ↓                  │
│ 🔒 Системные правила    Просмотр ›      │
│ ≡ Telegram   3 условия     Proxy   ▾  │
│ ≡ Apple      2 варианта    Direct  ▾  │
│ ≡ YouTube    5 условий     Proxy   ▾  │
│ ≡ Gemini     2 режима      Смешано ▾  │
│ ≡ RU         3 rule sets   Direct  ▾  │
│ ≡ Моё правило              Reject  ▾  │
│ По умолчанию               Proxy   ▾  │
╰────────────────────────────────────────╯
```
Routing: tap destination => menu with direct, reject, available groups/strategies/chains/endpoints by display name, missing references explicitly marked. Nonterminal/locked actions are not offered invalid destinations. Mixed variants open inline list; no bulk replacement without explicit selection. Tap row label => conditions/editor. Reorder only legal boundaries; preserve actual execution sequence (including separated variants, pinned system priority). Inline disable, duplicate/delete with dependency checks. Show exact matched rule and reason in route diagnostic.
```text
╭─ Telegram ─────────────────── Готово ─╮
│ Включено                           ✓  │
│ Маршрут                  Proxy      ▾  │
│ DNS                      Наследовать ▾ │
│ Условие режима           Все         ▾ │
│ Совпадение               Любое (OR) ▾  │
│ Rule sets                             │
│   telegram-srs    полный URL / ресурс │
│   + добавить / выбрать существующий  │
│ Домены                 +             │
│   t.me                               │
│ Суффиксы доменов       +             │
│   telegram.org                       │
│ IP/CIDR                +             │
│ Порты и диапазоны      +             │
│ Протокол / сеть        +             │
│ + вложенная группа AND/OR/NOT         │
│ Источник: встроено    [Сбросить]      │
╰────────────────────────────────────────╯
```
Condition editor: typed chips/multiline lists, CIDR/port/regex validation, bulk paste, full URL displayed/copy/edit in place. Rule set resource has name, tag (advanced), URL/local path, binary/source/inline, update interval, download detour/http_client, status and usage list; no fetch during open. Edit shared resource globally only with explicit indication; clone for one policy. Direct-IP and domains may share a policy only if action/order/scope equivalence established; no automatic dedup/merge.
```text
╭─ DNS ──────────────────────────── + ──╮
│ Основная схема    Remote → резерв  ▾  │
│ Bootstrap         System           ▾  │
│ Endpoint resolver Bootstrap        ▾  │
│ Схемы                                 │
│ ≡ Remote   DoH 1 → DoH 2          ›  │
│ ≡ Corp     корпоративный DNS       ›  │
│ Серверы                               │
│ DoH 1      https://…               ›  │
│ Local      System                   ›  │
│ FakeIP     198.18…      выключено    │
│ Политики: Apple → Local · …         › │
╰────────────────────────────────────────╯
```
DNS scheme editor: ordered servers, fallback strategy if core supports it, timeout, transport, detour and resolver; expose existing evaluate/respond/route without collapsing into false equivalence. Rule and DNS references edited from same policy; DNS page is another projection, same draft owner, not another write path. Show DNS graph and route loops before apply; preserve hijack protocol OR port 53 and corporate, MagicDNS, LocalDev exceptions.
```text
╭─ Узлы ─────────── поиск · фильтр ──────╮
│ Все · Основные · White · Russia · …  │
│ 🇬🇧 UK       2 соединения      42ms   │
│   доступен · Provider A / B           │
│   [в группу] [детали]                 │
│ …                                     │
╰────────────────────────────────────────╯
╭─ Группы и стратегии ───────────── + ──╮
│ Основные     21 узел    URLTest   ▾  │
│ White        6 узлов    Failover  ▾  │
│ Russia       4 узла     Manual    ▾  │
│ + группа / + стратегия               │
╰────────────────────────────────────────╯
╭─ Цепочки ──────────────────────── + ──╮
│ Россия → выход          [изменить]   │
│ ≡ 1 Russia    выбор Failover  ▾      │
│ ≡ 2 Основные   выбор URLTest   ▾      │
│ + hop                                │
│ Hop override: transport / DNS / …    │
╰────────────────────────────────────────╯
```
Nodes: one logical node row; connection variants/provenance on expansion; archive/history available, not duplicate list. Group composition independent of selection strategy; multiple strategies per group allowed, group memberships preview include/exclude reasons. Strategies expose manual/failover/hold/RR/URLTest/LX supported controls, probe URL/interval/tolerance/pool; don't fabricate support. Chains have ordered hops, picker and per-hop override, dependency/cycle check. Use actual detour compilation.
```text
╭─ Сети ─────────────────────────────────╮
│ Rubytech        ON   DNS · маршруты ›  │
│ Demo CD         OFF  DNS · маршруты ›  │
│ Tailscale       Через VPN          ▾   │
│ LocalDevVPN     ON                 ›  │
│ LAN             По профилю          ▾  │
╰────────────────────────────────────────╯
╭─ Источники и шаблоны ───────────── + ──╮
│ Happ             обновлён …      ›     │
│ Шаблон           xv.Standard    ▾     │
│ Пользовательские изменения    5  ›     │
│ [Обновить подписку] [Импорт/экспорт]   │
│ Конфликты обновления             ›     │
╰────────────────────────────────────────╯
```
Networks: independent corp endpoints, DNS, routes, dynamic DNS applicable only to owner; overlap diagnosis, private credentials; Tailscale auth and identity unchanged, MagicDNS/subnets, direct/VPN/off; LocalDev iOS-only with protected reject peer, unavailable Windows with reason. Transport/inbounds/LX: ordinary switches and typed fields, per-platform capabilities, inherited vs per-node/hop overrides, advanced unknown fields. Templates: real values from xv.Standard, copy, revisions, source/fallback URLs, user edits independent. Expert: source/effective/running comparison, raw JSON only, secure redaction and explicit reveal; one edit transaction, no parallel active writer.

## 4. Implementation map / non-regression sequence
1. Freeze accepted source refs and build artifacts. Capture anonymized golden baseline from actual xv.Standard and all combinations in CS2 scope. Verify iOS/Windows/YC current compiler copies and hash; no core bump without reason. B109 static audit does not prove parity.
2. Identity + projection contract in existing CS2 compiler modules, Swift catalog and desktop adapter. Establish persistent anchor mapping and exact no-op roundtrip; migrate legacy graph edits without loss. Tests first for concurrent changes, duplicate/missing/reordered rules, typed references, protected system rule changes.
3. Replace root routing/DNS/rule-set recursive entry with semantic projection; reuse existing CS2 editors (CS2ServicePolicyEditor, CS2AddressGroupEditor, CS2RuleSetEditor etc.) where safe. Existing rule replacement, not addition. One common draft and ownership for local/remote. Remove legacy duplicate routes only after parity/migration tests. Keep recursive StudioGraphValueEditor in Expert.
4. Nodes/groups/strategy/chain/network/template/transport screens use same draft and ownership; support profile-specific integrations. No visual-only substitute for semantic editing. Preserve original full object for fields not shown.
5. Windows parity and YC compiler compatibility; shared fixtures; no partial public release. Review each migration and platform capability with Gemini.
6. Build/release after review and acceptance. Core repo pipeline source is eliassmail-dotcom/sing-box, prior build branch build/b109-effective-studio-delivery; signing repo yfvlconf. Confirm new exact candidate run, artifact and checksum, personal signing, OTA latest.json matching build. Do not send prior B109 to OTA as proof.

## 5. Acceptance gates (all mandatory)
| ID | Scenario | Expected |
|---|---|---|
| A01 | Open remote and local active profile, network disabled | Real effective values shown, zero download, zero mutation |
| A02 | Tap Telegram destination in routing list | One picker; only target changes, no duplicate rule or order drift |
| A03 | Edit Apple conditions, add CIDR, port, domain, SRS URL | One rule editor, correct typed compile, unchanged unedited fields |
| A04 | Same group has mixed mode/target variants | Mixed shown; edit selected variant only; no accidental collapse |
| A05 | Reorder rules, protected corp/LAN/hijack priorities | Legal moves only; semantic diff and actual core match |
| A06 | Change DNS scheme through routing and DNS screen | Same draft value, no independent override, no cycles |
| A07 | Rename/reorder provider nodes, duplicate labels, remove/reappear | UUID/provenance retained or explicit conflict, never retarget |
| A08 | Provider changes rule B while user edits rule A | Independent changes merge; same-field change conflicts; no whole-array overwrite |
| A09 | Unknown action/fields, null, false, zero, arrays | No-op roundtrip semantic equality, unsupported visible in Expert |
| A10 | Cancel screen, global discard, reset inherit | Exact prior draft/state; no source mutation |
| A11 | Edit while connected; invalid config or reload failure | Validate before apply; prior source/overrides/running restored or explicit rollback error |
| A12 | Two corp independent/on together, Tailscale three modes, LocalDev | Golden graph/order/DNS parity; device checks |
| A13 | Gemini G modes, shared IP, Google exceptions, Russia/White chains | Existing golden behavior unchanged; ordinary policy editing; not separate architecture |
| A14 | iOS/Windows/YC shared fixtures and schema migration | Semantic equality except explicit platform differences |
| A15 | User can find and change each common setting | From relevant section, destination directly; conditions/URL one editor; no recursive field drill-down |
| A16 | Release | Required CI and device tests, signed IPA, personal OTA readback, Windows signed delivery, cloud health if changed |

## 6. Independent reviewer (Gemini)
Review the existing CS2 and CS2.1 documents plus this addendum and B109 code. Return PASS/FAIL per A01–A16 and per proposed ownership/identity rule. Challenge imported-rule identity reconciliation, default-rule matching, nonterminal actions, DNS cascade semantics, protected priority, native detour, no-op fidelity and rollback. Flag any design that creates a second configuration writer or hides real parameters. Check L×Box pinned specification features 001–009/016–019/024–026/030/033, Prizrak routing and Karing's supplied interaction example; identify transferable behavior and license boundaries, not superficial visual copying. Require concrete source/test evidence; distinguish design approval, static code presence, and live acceptance. Any unresolved architecture P0/P1 blocks release. This addendum is a proposed correction to an existing agreement, not approval of implementation. No production code or deployment is changed by this PR.
