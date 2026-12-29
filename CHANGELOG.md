## [1.20.1](https://github.com/playertwo1/Command/compare/command-v1.20.0...command-v1.20.1) (2026-12-29)


### Bug Fixes

* replace audio WinRT ComImport, harden UI a11y, and refactor routine builder ([#269](https://github.com/playertwo1/Command/issues/269)) ([a180803](https://github.com/playertwo1/Command/commit/a1808031cd57d286108b3d45d5d64c53d173c9ad))

# [1.20.0](https://github.com/playertwo1/Command/compare/command-v1.19.0...command-v1.20.0) (2026-12-27)


### Bug Fixes

* decode WebP thumbnails, harden SliderWriteThrottler, and tighten release/CI checks ([#266](https://github.com/playertwo1/Command/issues/266)) ([105ee45](https://github.com/playertwo1/Command/commit/105ee45d7278edf93047febd7a0568baeb6e4409))


### Features

* **a11y:** introduce AccessibleProgressIndicator and enforce spinner contract ([#263](https://github.com/playertwo1/Command/issues/263)) ([ec778df](https://github.com/playertwo1/Command/commit/ec778dfbfd4862fb877fd0a20b3fcf190ee727a2))
* competitor parity batch 2 (12 items) ([#248](https://github.com/playertwo1/Command/issues/248)) ([1db299e](https://github.com/playertwo1/Command/commit/1db299ec18cc02cc78a38d47881df9554ae57a1f))
* consolidate Core Batch 1 + Competitor Parity Batch 2 (31/31 items; supersedes [#247](https://github.com/playertwo1/Command/issues/247) & [#248](https://github.com/playertwo1/Command/issues/248)) ([#249](https://github.com/playertwo1/Command/issues/249)) ([0655f17](https://github.com/playertwo1/Command/commit/0655f1729edb20ec9f129a17d6021f5bd2ef5cad))
* host-managed icon pack library with unified search ([#241](https://github.com/playertwo1/Command/issues/241)) ([872a39c](https://github.com/playertwo1/Command/commit/872a39c0e4aa1dad33aeda7f177259ba4f89ba61))
* **stream:** hardware-accelerated H.264 streaming over WebSocket ([#243](https://github.com/playertwo1/Command/issues/243)) ([8b25eb2](https://github.com/playertwo1/Command/commit/8b25eb2bfc3bbb00dcb180e9fbe10a9b48680005))

# [1.19.0](https://github.com/playertwo1/Command/compare/command-v1.18.0...command-v1.19.0) (2026-12-25)


### Bug Fixes

* **audio:** add height-aware unified scroll audio layout and scrollable navigation rail ([#235](https://github.com/playertwo1/Command/issues/235)) ([5d2871f](https://github.com/playertwo1/Command/commit/5d2871fb0b6b6e12ae47cfd92c1cb271b5229630))
* **clipboard:** decode WebP via WinRT BitmapDecoder and preserve STA ArgumentException ([#250](https://github.com/playertwo1/Command/issues/250)) ([a8a8a40](https://github.com/playertwo1/Command/commit/a8a8a407a7cb9c16883af1cb7716cbf91d2203eb))
* **desktop:** replace floating toolbar overlay with docked responsive top bar ([#227](https://github.com/playertwo1/Command/issues/227)) ([6ed5f85](https://github.com/playertwo1/Command/commit/6ed5f850b62b8d5cdf4809cf5483e447aa9600cc))
* **theme:** add dark-scrim semantic tokens and migrate tinted primary controls ([#223](https://github.com/playertwo1/Command/issues/223)) ([097de73](https://github.com/playertwo1/Command/commit/097de7378fd024474d23f8cadc0a129e28d9e80b))
* **transfers:** defer upload banner, add mutation busy guards, danger styling, and 48dp mobile density ([#240](https://github.com/playertwo1/Command/issues/240)) ([11720fb](https://github.com/playertwo1/Command/commit/11720fbd24ba69adf250efee8ff5bc6e7f39c8b0))
* **transfers:** enable disk streaming and enforce UUID v4 upload session headers ([#245](https://github.com/playertwo1/Command/issues/245)) ([6510c31](https://github.com/playertwo1/Command/commit/6510c314dbca881104bacc98b6fabd70b516232b))


### Features

* **a11y:** add accessible profile reorder controls and section headings ([#221](https://github.com/playertwo1/Command/issues/221)) ([778b0a9](https://github.com/playertwo1/Command/commit/778b0a91c80884ba2c9629be51b6f02b0f3c2f2c))
* **a11y:** add shared viewport zoom controls and keyboard shortcut scope ([#259](https://github.com/playertwo1/Command/issues/259)) ([bc46157](https://github.com/playertwo1/Command/commit/bc46157d69467aa07048429c268b1c73b310ee3f))
* **a11y:** extend AccessibleSurface with press-and-hold pointer and keyboard lifecycle ([#231](https://github.com/playertwo1/Command/issues/231)) ([ed440ed](https://github.com/playertwo1/Command/commit/ed440ed8b5b0e67ffe505a36c0c8d4466ce3fe33))
* **a11y:** retrofit workflow primitives and tighten progress indicator contract tests ([#238](https://github.com/playertwo1/Command/issues/238)) ([fed0380](https://github.com/playertwo1/Command/commit/fed038027bce6c1881a408f21ce0f3a855db9aed))
* add dedicated deck trigger service for saved buttons ([#234](https://github.com/playertwo1/Command/issues/234)) ([85cf926](https://github.com/playertwo1/Command/commit/85cf92673cb3c1247271e866088888194068795a))
* add opt-in ADB reverse HTTPS USB bridge on dedicated port 4789 ([#228](https://github.com/playertwo1/Command/issues/228)) ([5b376bd](https://github.com/playertwo1/Command/commit/5b376bd636fc4895731cb68d913695ed62b88302))
* add remote window switcher, system menu, and Windows shortcut chips ([#222](https://github.com/playertwo1/Command/issues/222)) ([7406fee](https://github.com/playertwo1/Command/commit/7406fee4d43254d1a83b9725f86dcf7536b012be))
* add typed variable store, variable actions, conditions, and client-side label interpolation ([#230](https://github.com/playertwo1/Command/issues/230)) ([f9ba176](https://github.com/playertwo1/Command/commit/f9ba17629196d2a4ac69479cc139d01507018384))
* add unified multi-target slider API and deck widget ([#239](https://github.com/playertwo1/Command/issues/239)) ([dde0a81](https://github.com/playertwo1/Command/commit/dde0a81fb900a43006d2bc60ce01150181335e14))
* **app:** fold secondary AppBar actions into overflow menus on compact widths and highlight active file root ([#226](https://github.com/playertwo1/Command/issues/226)) ([91736d9](https://github.com/playertwo1/Command/commit/91736d9115f724792f23ddbd9d9d8cb52438172f))
* **app:** wire PC audio callbacks, platform gating, and fullscreen controls ([#224](https://github.com/playertwo1/Command/issues/224)) ([66c42d8](https://github.com/playertwo1/Command/commit/66c42d80e16d82cbd47277aa98e1e4cc9f634e2a))
* **clipboard:** two-phase image clipboard sync and volatile history ([#236](https://github.com/playertwo1/Command/issues/236)) ([957c993](https://github.com/playertwo1/Command/commit/957c993c7a2a9ad430dc7d1ef207056d2ecb3e52))
* consolidate Waves 1, 2, and 3 (42/42 CI, perf, UX/a11y, and competitor parity) ([#237](https://github.com/playertwo1/Command/issues/237)) ([84649a3](https://github.com/playertwo1/Command/commit/84649a319b1c78b9363ac2848646654c6f2c6c48))
* **deck:** add controller undo/redo history, button clipboard, and desktop shortcuts ([#225](https://github.com/playertwo1/Command/issues/225)) ([9c5b313](https://github.com/playertwo1/Command/commit/9c5b31375cfd9b4962504f42c4bfbacaff463480))
* **desktop-stream:** add fullscreen PC audio toggle and diagnostics HUD ([#242](https://github.com/playertwo1/Command/issues/242)) ([f6e10d4](https://github.com/playertwo1/Command/commit/f6e10d41181856b8d04db0ab5f3e7196d0059a80))
* persist host script toggle and show status in mobile editor ([#232](https://github.com/playertwo1/Command/issues/232)) ([e0668d9](https://github.com/playertwo1/Command/commit/e0668d9f720b1a1f79e544823e8e2cb8f6e8d51b))
* **transfers:** add client-side search and sorting to RemoteFileManager ([#255](https://github.com/playertwo1/Command/issues/255)) ([1fb8aa0](https://github.com/playertwo1/Command/commit/1fb8aa01862e339c2d1f40a9c870946a9d796bd8))


### Performance Improvements

* **clipboard:** serve cached host thumbnails with lazy bounded mobile loading ([#260](https://github.com/playertwo1/Command/issues/260)) ([0a55dba](https://github.com/playertwo1/Command/commit/0a55dba53b9466a7f768ef841b4f58fb992abbf6))
* **display:** cache display topology and serialize brightness writes asynchronously ([#258](https://github.com/playertwo1/Command/issues/258)) ([2e167fb](https://github.com/playertwo1/Command/commit/2e167fbbda1771ddda2cc60dd9ca00879a22dc86))
* **sliders:** run target adapters concurrently with Task.WhenAll ([#253](https://github.com/playertwo1/Command/issues/253)) ([67c2425](https://github.com/playertwo1/Command/commit/67c2425feaf0a64006bd067b3f1f33b833629d07))
* **usb-bridge:** cache adb path, skip redundant reverse spawns, and narrow sync lock ([#257](https://github.com/playertwo1/Command/issues/257)) ([bfbf6eb](https://github.com/playertwo1/Command/commit/bfbf6eb3af922ad8baa7005ff087e2ef102edea6))

# [1.16.0](https://github.com/playertwo1/Command/compare/command-v1.15.1...command-v1.16.0) (2026-12-18)


### Bug Fixes

* **a11y:** resolve status_page merge with main and migrate split home pages to accessible wrappers ([7c115c5](https://github.com/playertwo1/Command/commit/7c115c5516fde1e5a4a85d25cd91cead9aabb701))
* **a11y:** unlock PWA orientation and replace blank docs tables with definition lists ([1c6b985](https://github.com/playertwo1/Command/commit/1c6b985663e372d044a5b3874a99e05ae38436ce))
* **app:** corrige integração de PIN guard, dispositivos pareados e alvos acessíveis na main ([bb18737](https://github.com/playertwo1/Command/commit/bb1873782d457c86e0cfa8e1fab4d1a7ede0f029))
* **app:** migrate deprecated DropdownButtonFormField.value and Switch.activeColor ([#56](https://github.com/playertwo1/Command/issues/56)) ([d826f79](https://github.com/playertwo1/Command/commit/d826f7904fb6737fd4e928d195a9ea01b9ecdd5d))
* **app:** migrate remaining flutter/material imports to material_ui ([1ec6be5](https://github.com/playertwo1/Command/commit/1ec6be56a048264c7d213406bba01f7f09067d39))
* **app:** migrate remaining flutter/material.dart imports to material_ui ([f7a1e73](https://github.com/playertwo1/Command/commit/f7a1e737472dcf6fb3ec8482a3fbd97624f0fce7))
* **app:** migrate remaining flutter/material.dart imports to material_ui ([5d4909a](https://github.com/playertwo1/Command/commit/5d4909a5a7ea3691c0b3addadd6831b8dfa6e74e))
* **app:** migrate remaining flutter/material.dart imports to material_ui ([7300f46](https://github.com/playertwo1/Command/commit/7300f4645804ed8763ef822838fa503998f38374))
* **app:** migrate remaining flutter/material.dart imports to material_ui ([67b8c81](https://github.com/playertwo1/Command/commit/67b8c811e77f6b092ae1e4af08c97c0387a1152f))
* **app:** migrate remaining flutter/material.dart imports to material_ui ([cbf44d6](https://github.com/playertwo1/Command/commit/cbf44d6db02e5ccd094ad81242c67b60f7acfba4))
* **app:** migrate remaining material.dart imports to material_ui ([561564d](https://github.com/playertwo1/Command/commit/561564d780823bd35b17608db2c4dca455711a27))
* **app:** restore trackpad gestures, expand shortcut keys, and handle idle timeouts ([c11bb1f](https://github.com/playertwo1/Command/commit/c11bb1f87ca50789cef43c874690937f32ba5f6e))
* **app:** use dart:io WebSocket directly in PinnedWebSocketTransport ([e6c38f0](https://github.com/playertwo1/Command/commit/e6c38f0360f3ccc4b4d7b038c462ef0690b069c0))
* **app:** use intrinsic-height responsive layout for status cards ([ee21140](https://github.com/playertwo1/Command/commit/ee2114023edf8f8a40b7ce853ac63df524c4c806))
* **app:** wire reconnection fallback, fix ping probe, and improve offline banner ([#48](https://github.com/playertwo1/Command/issues/48)) ([d6682b4](https://github.com/playertwo1/Command/commit/d6682b40c1462b48de307387ec9c39cf85240e96))
* **CommandPC:** restaura Log.Debug e supressões CA1031 após merge com main ([#110](https://github.com/playertwo1/Command/issues/110)) ([a26c23c](https://github.com/playertwo1/Command/commit/a26c23c1445739798b4d53e3eaf4841aeb5fbc93))
* **landing:** make API code block focusable and hide decorative link SVGs ([#39](https://github.com/playertwo1/Command/issues/39)) ([a3cc44a](https://github.com/playertwo1/Command/commit/a3cc44a1cbc300e770c3e3d67a6b07e725c617a2))
* **landing:** reflow header at 320px, add mobile menu, skip link, and aria-current location ([5c936f1](https://github.com/playertwo1/Command/commit/5c936f1e568e4009b5b260c2b6b78691362932ba))
* **landing:** resolve WCAG 2.2 focus order, target size, contrast, and label issues ([64cdb7f](https://github.com/playertwo1/Command/commit/64cdb7f91db56e0af6d3f71db86685f6b55a7c7a))
* **merge:** preserve 5-tab HomePage, PcOverviewController, and i18n keys from main ([7dc5518](https://github.com/playertwo1/Command/commit/7dc551847dfba870df422658ad0f2d914f6524e7))
* **power:** falha ao atualizar o histórico de job não derruba a ação de energia ([#110](https://github.com/playertwo1/Command/issues/110)) ([594758e](https://github.com/playertwo1/Command/commit/594758eb1142479878d0ea94dcacd5956b61a4b0))
* properly resolve origin/main merge conflicts for 5-tab StatusPage architecture ([1c2b90b](https://github.com/playertwo1/Command/commit/1c2b90b3ed34d347b6cc67259be0fafe2bbcb116))
* resolve main merge and wire Dock Mode through ActionsPage and PcOverviewController ([1a7289b](https://github.com/playertwo1/Command/commit/1a7289bd1f7f0e7f68981ab3707ed950ea00410d))
* **test:** fake de SignalRService segue a assinatura nova de updateUrl ([c1af556](https://github.com/playertwo1/Command/commit/c1af5568b222da84cf76c4b6389b55826c7ffddf)), closes [#115](https://github.com/playertwo1/Command/issues/115) [#116](https://github.com/playertwo1/Command/issues/116)
* **test:** para o polling do HomeController no fim do teste de roteamento ([#107](https://github.com/playertwo1/Command/issues/107)) ([160db3a](https://github.com/playertwo1/Command/commit/160db3a584d554125a2cf66ab44215e7e6400a52))
* **test:** satisfy only_throw_errors lint in dock_mode_test.dart ([4292e9b](https://github.com/playertwo1/Command/commit/4292e9b304ec75c794845cb02b682ea165f321d0))
* **web:** set root HTML lang, sync runtime locale, and enable eager semantics ([#58](https://github.com/playertwo1/Command/issues/58)) ([690fd2c](https://github.com/playertwo1/Command/commit/690fd2c5fc99a30a2fa34d0eacf32dba24cd7344))
* **website:** improve WCAG 2.2 AA contrast for docs accent and landing controls ([ae4898e](https://github.com/playertwo1/Command/commit/ae4898eb229e8cf59b3998b561d9516a4e3d482e))


### Features

* **a11y:** add AccessibleImage atom and migrate all 21 image calls ([e19122d](https://github.com/playertwo1/Command/commit/e19122da158bea11ea3c3e70abe2b7d50fc86c38))
* **a11y:** add AccessibleStatusRegion atom and DeckTile error semantics ([2587353](https://github.com/playertwo1/Command/commit/258735394e54fc3a2aaa6a9a559d40179fe5127c))
* **a11y:** add labeled core button, FAB, and slider wrappers ([79ca635](https://github.com/playertwo1/Command/commit/79ca635a9cc55d68dddaeac5d03e598471f3c0c7))
* **a11y:** adopt shared accessible target primitives across five controls ([20cbcfc](https://github.com/playertwo1/Command/commit/20cbcfca539a59d0507b1cb1e36f208c19228d1b))
* **a11y:** extend AccessibleSurface and add LabeledSwitchRow and LabeledTextField atoms ([347a05e](https://github.com/playertwo1/Command/commit/347a05e76d00051de7ee20eaf8760ac5e2f99df7))
* **a11y:** extend AccessibleSurface and unify remote input controls ([29a11b0](https://github.com/playertwo1/Command/commit/29a11b070beb4c8f8519c7239c90c68169823091))
* add bundled starter templates with mobile and Elgato profile import ([fd07282](https://github.com/playertwo1/Command/commit/fd0728249ef482d0f63283667c268d7a99f457b9))
* add connection troubleshooter, mDNS UDP 5353 firewall rule, and Bridge diagnostics ([e6e440b](https://github.com/playertwo1/Command/commit/e6e440be97a0e0c14793a3f2e01fc88baf69ad7f))
* add press-to-record hotkey editor for PC and mobile ([d9a7098](https://github.com/playertwo1/Command/commit/d9a7098dea926f2fe256c27b36ecc3769769af26))
* add unified paired device management across Bridge tray and Security Center ([454d6b7](https://github.com/playertwo1/Command/commit/454d6b740542bf045418c050f4f35b886e9ee207))
* **android:** add Flutter-bridged shortcuts, widget, Quick Settings tile, and OS notifications ([75c0446](https://github.com/playertwo1/Command/commit/75c04466f8b19ca59a5ed464adb93ae81f36306b))
* **android:** route shortcuts and notifications to target tabs with single-channel alerts ([1b6fb95](https://github.com/playertwo1/Command/commit/1b6fb95f65d11272b0c815e9a81459403770e678))
* **app:** add reusable AccessibleSurface wrapper for keyboard, focus, semantics, and target size ([162e4d9](https://github.com/playertwo1/Command/commit/162e4d97ee9e8672a12516300a835ec13b23c693))
* **app:** split StatusPage into 5 tabs and Detalhe do PC sub-page ([4f41dc9](https://github.com/playertwo1/Command/commit/4f41dc988b4cfd6fe1dc13ab2bb1026d4dd53d6b))
* **backup:** unify v2 encrypted deck backups with native mobile file export and restore ([1d3aea3](https://github.com/playertwo1/Command/commit/1d3aea390e555d575575a9fd6919b3536eaecc30))
* **deck:** add explicit folders, synced mobile profile management, and drag-to-swap ([f05fce4](https://github.com/playertwo1/Command/commit/f05fce41973a237b06b99f4f2a9df5304f1b34b3))
* **dock:** make Dock Mode reactive with SignalR telemetry and action feedback ([28a9134](https://github.com/playertwo1/Command/commit/28a9134a19a17df4731d91f520de70076b39ac57))
* **i18n:** unify Flutter and Android localization with bilingual quick commands and parity checks ([a95d232](https://github.com/playertwo1/Command/commit/a95d23282429115d355052873c8b23495a895f9c))
* **media:** add Now Playing player switcher and seek bar ([0d47a57](https://github.com/playertwo1/Command/commit/0d47a5799ddb8f27b9f70a1ea80cf36c497577b7))
* **remote-input:** add live typing mode with ordered KeyboardInputQueue ([428dab5](https://github.com/playertwo1/Command/commit/428dab54a31eac49e977bfa55be55138417591ae))
* **remote-input:** coalesce pointer deltas with single in-flight HTTP queue ([537d5ff](https://github.com/playertwo1/Command/commit/537d5ffde2d3579faa9beee1f26332bce520b130))
* return action execution errors and show tile tap feedback ([5647c1f](https://github.com/playertwo1/Command/commit/5647c1ffc7c5ca4fe024746816aaac06633083f0))
* **routines:** surface PC routines in Ações tab with explicit Android shortcut binding and 4-digit PIN enforcement ([684451d](https://github.com/playertwo1/Command/commit/684451d84fc0e96a0e4d8d4e1d9ac454053b178a))
* **security:** persist custom PIN guard and enforce across critical actions ([#75](https://github.com/playertwo1/Command/issues/75)) ([4e1e565](https://github.com/playertwo1/Command/commit/4e1e56516ac75a9c676e2875e1755113d4c19db6))
* **security:** route mobile traffic over pinned HTTPS with per-device bearer tokens ([ffa8374](https://github.com/playertwo1/Command/commit/ffa8374238f5090f174d5ccc0a8afb4516b91431))
* **security:** unify critical action guard with local PIN recovery and i18n ([53f1a73](https://github.com/playertwo1/Command/commit/53f1a732d74bf44b1a29995f365b9f773d4443ec))
* **stream-deck:** add shared row, column, and nudge controls to ButtonPropertyPanel ([#62](https://github.com/playertwo1/Command/issues/62)) ([183be03](https://github.com/playertwo1/Command/commit/183be03cf84a4962459326d3fec65654e7786f2d))
* **ui:** add shared state-feedback widgets and adopt across four screens ([381ff1c](https://github.com/playertwo1/Command/commit/381ff1c3e15c3fb79532535e7c9172190b8280ed))


### Performance Improvements

* **app:** add bounded LRU cache for decoded base64 images ([eb47038](https://github.com/playertwo1/Command/commit/eb47038ea64fa996e093f93c8e5fc1e21fa698c3))
* **app:** scope StatusPage Watch builders to telemetry cards and compute SignalR debug strings lazily ([fef6565](https://github.com/playertwo1/Command/commit/fef65657b4f536e15817c86f4f49e5296fa66bb3))
* **app:** use persistent scan cursor and Uint8List buffer for MJPEG framing ([#52](https://github.com/playertwo1/Command/issues/52)) ([3168feb](https://github.com/playertwo1/Command/commit/3168feba65a742728671d0a27f248dadf8a7a836))
* **CommandPC:** reuse persistent capture worker thread with async capture ([62aacb8](https://github.com/playertwo1/Command/commit/62aacb86ca04b464750bf3abc25d6a5bedd75e8f))
* **mixer:** cache process icons and remove duplicate mixer snapshots ([05ccb18](https://github.com/playertwo1/Command/commit/05ccb18d361de4321271bc7f5798883f3ea191c1))
* **telemetry:** push 60s history on connect and broadcast single-sample deltas ([28f4440](https://github.com/playertwo1/Command/commit/28f4440d236493750b8b90579d9831d9ed901f90))
* **transfer:** replace global streaming lock with per-session locks and in-memory index ([#50](https://github.com/playertwo1/Command/issues/50)) ([fc1f02d](https://github.com/playertwo1/Command/commit/fc1f02d0cceefe084b254427c66e798e85df0f61))
* **tuya:** run bounded parallel fetches and narrow connection locking ([#54](https://github.com/playertwo1/Command/issues/54)) ([a166ffa](https://github.com/playertwo1/Command/commit/a166ffac924433adf0b805c88b975cad69d64b4c))

# [1.12.0](https://github.com/playertwo1/Command/compare/command-v1.11.0...command-v1.12.0) (2026-12-06)


### Features

* **tuya:** liga estado real ao TuyaService e adiciona controle de brilho ([35e2b30](https://github.com/playertwo1/Command/commit/35e2b301bf758aa7e1f20b18b69fdbe23ac2e4b0))

# [1.11.0](https://github.com/playertwo1/Command/compare/command-v1.10.0...command-v1.11.0) (2026-12-04)


### Features

* **deck:** duplicar e mover botões entre perfis pelo celular e PC ([0a9a0f3](https://github.com/playertwo1/Command/commit/0a9a0f3545c4724681e320542c0f2d8d9461a91a))
* **deck:** permitir arrastar botões no modo de edição móvel ([1cabfbf](https://github.com/playertwo1/Command/commit/1cabfbf24d09d3782806699bfd434462a6e23c98))
* enviar arquivos grandes em blocos retomáveis ([4b0f66f](https://github.com/playertwo1/Command/commit/4b0f66f86d1ce6f3b73619c44501d9568193d56a))
* **midia:** abas ambiguas vao para a unica que esta tocando; senao recusa ([ad04c8e](https://github.com/playertwo1/Command/commit/ad04c8e36e19afa4ce51fa448a2b564d320a3025))
* **midia:** controla só a sessão pedida, sem chutar quando é ambígua ou sumiu ([021f2de](https://github.com/playertwo1/Command/commit/021f2de7dfc777dc85e24315a213242a43c1de07))
* **trackpad:** paisagem na rota Android e prévia MJPEG fluida sem dupla codificação ([3139d16](https://github.com/playertwo1/Command/commit/3139d16084de452523b185faf775a5fce527ff68))
* **tuya:** estado real do botão atrás de interface, sem inversão otimista ([a19c280](https://github.com/playertwo1/Command/commit/a19c2806cb61796170ca02c1b8e49d9a2153d7a7)), closes [#8](https://github.com/playertwo1/Command/issues/8)
* **wol:** Wake-on-LAN por PC com diagnóstico e confirmação [skip ci] ([df24981](https://github.com/playertwo1/Command/commit/df249813162231f5472259c27337535382266a60)), closes [#7](https://github.com/playertwo1/Command/issues/7)

# [1.9.0](https://github.com/playertwo1/Command/compare/command-v1.8.0...command-v1.9.0) (2026-11-08)


### Features

* **app:** pick a real file and choose the PC destination folder when sending ([962993d](https://github.com/playertwo1/Command/commit/962993d1da3858f29d610b847f593170434b5a0c))

# [1.8.0](https://github.com/playertwo1/Command/compare/command-v1.7.1...command-v1.8.0) (2026-11-07)


### Features

* **app:** add Android manual update checker ([ed38814](https://github.com/playertwo1/Command/commit/ed388143abe9e85b18a051398d4fde42742c8304))

## [1.7.1](https://github.com/playertwo1/Command/compare/command-v1.7.0...command-v1.7.1) (2026-11-07)


### Correções e mudanças

* **app:** mantém a lista vazia após excluir a última rotina e preserva a lista já exibida quando falha a atualização ([47523d2](https://github.com/playertwo1/Command/commit/47523d2e03c69b90e394ba659a0638ce8c3cc3f1))
* **pc:** atualiza o executável e a identidade do Windows para Command, com ícone do tray alinhado ao app e migrações legadas preservadas ([47523d2](https://github.com/playertwo1/Command/commit/47523d2e03c69b90e394ba659a0638ce8c3cc3f1))
* **release:** aplica a versão semântica ao APK Android ([8f2d032](https://github.com/playertwo1/Command/commit/8f2d0320d439217bcf48841e7c2e2bcc6b28fdb8))

# [1.7.0](https://github.com/playertwo1/Command/compare/command-v1.6.2...command-v1.7.0) (2026-11-05)


### Bug Fixes

* **app:** tira o caminho do JDK local do gradle.properties ([dc30d64](https://github.com/playertwo1/Command/commit/dc30d64e3912bab017fb0a8f7ababd6690c57f80))
* **release:** tags do semantic-release no formato command-v<versão> ([826839e](https://github.com/playertwo1/Command/commit/826839e597816fd78e5f70a8bcad1a139b914feb))


### Features

* **pc:** temperaturas sem admin, histórico de temperatura, atalhos e atualização do exe ([06d5a48](https://github.com/playertwo1/Command/commit/06d5a484702096d592e2bd809f5f77cfb8c71e82))

# Changelog

## [1.6.0] — 2026-11-02 (Identidade Visual Oficial Android, Ícones Adaptativos e Ações Expandidas)
- **Identidade Visual e Nome Oficial no Android:**
  - Configurado `android:label` e `@string/app_name` como **"Command"** no manifesto Android (`AndroidManifest.xml` e `strings.xml`), eliminando a exibição residual do protótipo no instalador de pacotes do sistema.
  - Implementação completa de ícones adaptativos nativos (`mipmap-anydpi-v26/ic_launcher.xml`) com background `#13101B` e safe zone centralizada de 72dp compatível com launchers modernas (Samsung One UI, Google Pixel, etc.).
  - Geração de ícones legados e redondos em todas as densidades (`mdpi`, `hdpi`, `xhdpi`, `xxhdpi`, `xxxhdpi`).
  - Atualização do título raiz, splash page, welcome page e manifesto PWA Web (`manifest.json`) com tema e paleta ametista.
- **Expansão de Ações do PC e Internacionalização:**
  - `CatalogAppProvider`: abertura de aplicativos catalogados por ID tipado.
  - Controles de energia do Windows: desligamento (`shutdown`), reinicialização (`restart`) e alteração de perfil de energia (`setPowerMode`: economia, equilibrado, desempenho).
  - Dicionários de localização em inglês (`Localization.en.cs`) e português atualizados.
- **Validação e Homologação:**
  - 399/399 testes C# aprovados (`dotnet test`).
  - 247/247 testes Flutter aprovados (`flutter test`), 0 erros e 0 avisos em `flutter analyze`.

## [1.5.0] — 2026-10-26 (Multi-PC Simultâneo, Entrada Remota e Resiliência — Onda v1.5)
- **Multi-PC Simultâneo e Painel Reativo (M0 & M1):**
  - Conexões SignalR paralelas para até 2 PCs simultâneos com telemetria em tempo real (CPU, RAM, Uptime e RTT).
- **Entrada Remota, Trackpad e Teclado Virtual (R0 & R1):**
  - API tipada `/api/v1/input`, trackpad multitouch e teclado virtual com bloqueio nativo em UAC/Lock (`423 Locked`).
- **Prévia ao Vivo e Toque-para-Clicar (R2):**
  - Streaming MJPEG e mapeamento de coordenadas relativas da tela do PC.
- **Descoberta mDNS e Transferências Retomáveis em Blocos de 4 MiB (D0 & T0):**
  - Anúncio `_command._tcp.local`, reconexão em cascata e transferência de arquivos em blocos de 4 MiB com integridade SHA-256.
- **Instalador Velopack e Migração DPAPI (I0):**
  - Instalador `Command-Setup.exe` na sessão do usuário e migração transparente de dados legados.

## [1.1.0] — 2026-10-18 (Correção do Configurador Web Local e Empacotamento `wwwroot`)
- **Correção de `401 Unauthorized` ao acessar `http://localhost:4787/`:**
  - **Causa raiz:** Na distribuição `v1.0.0`, o diretório `wwwroot/` (contendo o build do configurador web em Flutter) não havia sido incluído no pacote publicado. Sem `wwwroot/index.html`, o `StaticFileMiddleware` não interceptava a rota `/` e a requisição caía no `FallbackPolicy` de autorização da API (`RequireAuthenticatedUser` via `X-API-KEY`), retornando `401 Unauthorized`.
  - **Correção no Backend (`Program.cs` e `DroidDeck.csproj`):** Configuração explícita de `UseContentRoot` e `UseWebRoot(Path.Combine(contentRoot, "wwwroot"))` no `WebHostBuilder` (garantindo resolução correta mesmo quando iniciado fora do diretório do executável) e adição de `<CopyToPublishDirectory>PreserveNewest</CopyToPublishDirectory>` para `wwwroot\**`.
  - **Automação de Build Web (`scripts/deploy-web.ps1`):** Detecção automática do SDK Flutter local homologado (`research/upstream/.tools/flutter`) e empacotamento completo de `wwwroot/` no artefato oficial `command-bridge-v1.1.0-win-x64.zip`.
  - **Atualização de Versão:** Canal estável atualizado para `1.1.0` no `UpdateVerificationService`, `DroidDeck.csproj`, `app/pubspec.yaml` (`1.1.0+11`) e suíte de testes (`301/301 C# PASS`).

## [1.0.0] — 2026-10-18 (Release de Produção — Onda v1.0)
- **Permissões Granulares por Dispositivo e Biometria/PIN (D-005):**
  - Implementação de política de segurança no Backend (`ISecurityPolicyService`, `SecurityPolicyService`) com controle de perfis (`FullControl` vs `ViewerOnly`) e auditoria de ações sanitizada em `SecurityAuditEntryDto`.
  - Guardião de segurança no aplicativo Flutter (`BiometricGuardService`) exigindo validação de PIN/Biometria antes de mutações e ações críticas.
- **Backup e Restauração Criptografada AES-256-GCM + PBKDF2-SHA256:**
  - `EncryptedBackupService`: exportação e restauração atômica de rotinas customizadas, permissões e políticas em pacote criptografado com derivação PBKDF2 (100.000 iterações), nonce de 12 bytes, tag de autenticação GCM de 16 bytes e validação por hash SHA-256.
  - Interface visual `EncryptedBackupSheet` no Flutter para backup e restauração rápida via clipboard/JSON seguro.
- **Verificação Segura de Atualizações e Integridade Velopack:**
  - `UpdateVerificationService` com consulta de versão do canal estável (`1.0.0`) e validação criptográfica de integridade de novos pacotes binários SHA-256.
  - Card `SecurityCenterCard` Amethyst Dark na `StatusPage` do Flutter exibindo integridade do sistema sob demanda.
- **Autodiagnóstico de Estabilidade de Longa Duração (Bridge QA Monitor):**
  - `SystemStabilityMonitor`: monitoramento do processo da Bridge (RAM WorkingSet, Handles Win32, Threads ativas e Uptime) com classificação preventiva de saúde (`Healthy`/`Warning`).
- **Homologação e Pacotes de Produção:**
  - 100% dos testes aprovados: **301/301 testes C# PASS**, **160/160 testes Flutter PASS** (Total: **461 testes automatizados**), `flutter analyze` exit 0.
  - Validação de fluxo E2E no emulador Android Pixel 9 via Maestro (`flow_command_v10.yaml`).
  - Geração e assinatura dos pacotes oficiais `command-bridge-v1.0.0-win-x64.zip` e `command-app-v1.0.0.apk` com hashes SHA-256 publicados.


- Realizado fork in-tree completo do repositório upstream [DroidDeck v1.9.1](https://github.com/ggfto/DroidDeck) (`5cd2ddc`).
- Mantida 100% da árvore funcional upstream: backend .NET 8 WinForms/ASP.NET Core/SignalR (`DroidDeck/`), app móvel e configurador web Flutter (`app/`), suíte de testes xUnit (`tests/Command.Tests/`), documentação e scripts.
- Restaurados todos os módulos nativos do DroidDeck: OBS Studio WebSocket, Discord RPC, Tuya / Smart Life, Soundboard (MyInstants), Audio Mixer por aplicativo, controles de mídia WinRT, Steam game launcher, profiles e multi-actions.
- Modelo de pareamento e segurança mantido estritamente no padrão do DroidDeck (API Key local protegida por DPAPI, loopback key endpoint `/api/pairing/local-key`, protocolo URI `droiddeck://pair`, portas 4787 e 7573).
- Preparação para expansão com módulos de telemetria Command e tema visual Amethyst Dark.

## Revisão documental — 2026-10-13
- Transcrito o manual do MVP em `docs/MANUAL_MVP.md` (o `.docx` segue como fonte).
- `ROADMAP.md`: fluxos FL-1…FL-5, coluna de estado por fase, pinning via QR, firewall consentido, relógio do Bridge, rotas iniciais do contrato, modelo de ameaças, riscos e pós-MVP. Escopo, fases e metas inalterados.
- Nomenclatura de gates alinhada a F0–F9; checklist com tabela por fase; decisões D-004–D-006 abertas.
- Adicionados `.gitattributes` (LF) e padrões de chaves de assinatura/artefatos Android e .NET ao `.gitignore`.
- Removida `COMMAND_Pacote_Planejamento/`, cópia idêntica do manual da raiz e do roadmap original em `docs/history/`.

## Roadmap aprovado e repositório — 2026-10-12
- Aprovado o roadmap do MVP v0.1 com dez fases, F0–F9.
- Promovido o plano aprovado a `ROADMAP.md`; roadmap anterior arquivado em `docs/history/`.
- Início do trabalho definido em F0-01, com auditoria de ambiente antes de selecionar as bases.
- Criado o repositório GitHub privado `playertwo1/Command` e conectado ao diretório local.

## Bootstrap — 2026-10-12
- Criado o esqueleto documental do Command a partir do kit `ideias_standard`.
- Preservados o manual do MVP e o roadmap originais.
- Adicionadas 16 capturas de telas e duas imagens de apoio do projeto Stitch, com manifesto e hashes.
- Criados diretórios preparados para F0–F1; nenhum código de app ou Bridge iniciado.

---

## Histórico de lançamentos DroidDeck (Upstream)

### [1.9.1](https://github.com/ggfto/DroidDeck/compare/v1.9.0...v1.9.1) (2026-10-16)

#### Bug Fixes
* **log:** divide o log em 5 MB, so avisos das requisicoes do ASP.NET e apaga o log antigo gigante ([3dfd543](https://github.com/ggfto/DroidDeck/commit/3dfd543b347cf188ade4740f438fb908bcdcf260))
* **midia:** erro de thread errada recria o gerenciador de midia em vez de repetir a cada consulta ([742104e](https://github.com/ggfto/DroidDeck/commit/742104ec8850db8279e140b4dcc93257862cc499))

### [1.9.0](https://github.com/ggfto/DroidDeck/compare/v1.8.0...v1.9.0) (2026-10-16)

#### Bug Fixes
* **obs:** pausar a gravacao nao mostra mais o botao como parado ([04586ee](https://github.com/ggfto/DroidDeck/commit/04586ee453df9501577c26e6101a0321ef10eeee))

#### Features
* app e PC em ingles (segue o idioma do celular, com escolha em Aparencia) ([8001310](https://github.com/ggfto/DroidDeck/commit/8001310820fc97d9f9924cd1361411137598708d))
* **app:** base de idiomas (tr, escolha do idioma, Accept-Language) ([05144e5](https://github.com/ggfto/DroidDeck/commit/05144e5c4ef789dd00109226c977371e0601643f))
* **app:** varios PCs pareados, com troca pela barra do deck e deck guardado por PC ([7c0f5a5](https://github.com/ggfto/DroidDeck/commit/7c0f5a590b4aa3e1d26bfbea6354a1a45e07537c))
* botoes de dois estados (liga/desliga no PC, rotulo e icone do ativo) e botoes de informacao (relogio, clima, tocando agora, comando, URL) ([8a4a763](https://github.com/ggfto/DroidDeck/commit/8a4a7631ddf64fd2a49d181f65b1b650de2bf117))
* gravar macro pelo teclado do PC na multi-acao (so no configurador local) ([1b8f5ab](https://github.com/ggfto/DroidDeck/commit/1b8f5abd34c98ed25fa225b07d60c2c439ee1eb8))
* integracoes com Home Assistant, Spotify, Twitch e YouTube, com tela de conta comum e lista de integracoes ([e72b225](https://github.com/ggfto/DroidDeck/commit/e72b225b0537be3026c880db18c0e9d87758b9c1))

### [1.8.0](https://github.com/ggfto/DroidDeck/compare/v1.7.0...v1.8.0) (2026-10-16)

#### Bug Fixes
* **app:** versiona a pasta backup/ do app, que o .gitignore do Visual Studio ignorava ([d3b9d96](https://github.com/ggfto/DroidDeck/commit/d3b9d9643aee6e3e5e68f8f3a63f31cd3955c588))
* **deck:** salvar um perfil nao muda mais a ordem dos perfis ([87c7346](https://github.com/ggfto/DroidDeck/commit/87c7346b4b0149c4bf2a2d8d86aafc6bc5211be2))
* **timer:** zerar um contador volta a contagem para 0 ([37650e5](https://github.com/ggfto/DroidDeck/commit/37650e560c8cbd106a3990bd37f219c25e8b0fb2))

#### Features
* **app:** vibracao ao tocar nos botoes do deck ([1d39da4](https://github.com/ggfto/DroidDeck/commit/1d39da47d2e060ec76c645e4fff09843c0c6a41b))
* perfil pelo app em foco, backup, toque longo/duplo, deck offline e jogos da Steam ([18e736d](https://github.com/ggfto/DroidDeck/commit/18e736d772725b1ab015c3b24e7ee6fe9d84a605))
* timer/pomodoro/contador, requisicao HTTP, acoes do Windows e mais acoes do OBS ([143d5d8](https://github.com/ggfto/DroidDeck/commit/143d5d810c9759fa413bc1bd1bd2f5761cbd07ba))
* **windows:** instalador com atualizacao automatica e liberacao do firewall ([29cab1c](https://github.com/ggfto/DroidDeck/commit/29cab1cff73a493482d53ac9766d163e3c434be8))

### [1.7.0](https://github.com/ggfto/DroidDeck/compare/v1.6.0...v1.7.0) (2026-10-15)

#### Bug Fixes
* **app:** tela do Discord mostra que as credenciais estao salvas no PC ([60690a5](https://github.com/ggfto/DroidDeck/commit/60690a516f424bd73b9fd6d1d9d86808df733178))
* **discord:** autorizacao revogada para de ser repetida em silencio ([b1e3777](https://github.com/ggfto/DroidDeck/commit/b1e3777f1fc193d75df09396e97d0b8d727911a1))
* **discord:** falha persistente de conexao aparece no log ([0e2189f](https://github.com/ggfto/DroidDeck/commit/0e2189f73ed8c3240b478880e31d90abf5b16507))

#### Features
* **app:** temas, cor de destaque, estilos de botao e modo so deck ([85d2785](https://github.com/ggfto/DroidDeck/commit/85d278570b867ad8d955e486a06d312ae9829696))

### [1.6.0](https://github.com/ggfto/DroidDeck/compare/v1.5.0...v1.6.0) (2026-10-01)

#### Bug Fixes
* **app:** remove o OneSignal ([e8a650f](https://github.com/ggfto/DroidDeck/commit/e8a650f7b91b8fd6a21c9ffbf24e5db3a5750e7b))
* **discovery:** responde com o IP da interface que alcanca o celular ([f523ed4](https://github.com/ggfto/DroidDeck/commit/f523ed40ebbc8eb802e9ec4114ab0546c4f09e98))
* **security:** acoes que executam codigo so sao criadas no PC ([c3214e0](https://github.com/ggfto/DroidDeck/commit/c3214e097acc68e5997d891a9dada6b13d8062ec))
* **security:** cifra os segredos em disco com DPAPI ([9b7c44f](https://github.com/ggfto/DroidDeck/commit/9b7c44fc99f73ff73f4cd8158e9b66d6ea113eed))
* **soundboard:** cache com nome estavel, download limitado e teto de tamanho ([74dab64](https://github.com/ggfto/DroidDeck/commit/74dab64c983ff80ec0978dd19257478ed83bbc88))
* **tuya:** reconecta apos falha no boot e grava o tuya.json de forma atomica ([924cd8f](https://github.com/ggfto/DroidDeck/commit/924cd8fd989fb120acae32b86da077260bbefea5))

#### Features
* **app:** tela de boas-vindas que leva ao DroidDeck para Windows ([99c7688](https://github.com/ggfto/DroidDeck/commit/99c76889686fb7fa11e934d54a1240eeb4f43beb))
* **hotkey:** envia teclas com SendInput e aceita a tecla Windows (#) ([15ba488](https://github.com/ggfto/DroidDeck/commit/15ba488c360b214b51583d9f2129399b1bdbe188))

### [1.5.0](https://github.com/ggfto/DroidDeck/compare/v1.4.0...v1.5.0) (2026-08-19)

#### Bug Fixes
* **app:** reconecta o SignalR quando a conexao inicial falha ([1b1e812](https://github.com/ggfto/DroidDeck/commit/1b1e812673db4cb76fc61276f4bb755674ce454b))
* **media:** comando do usuario para de ser descartado em silencio ([36ea4d1](https://github.com/ggfto/DroidDeck/commit/36ea4d1d58fc51919561cc46f77bcf8f81c27c99))

#### Features
* **mixer:** botoes de volume de dispositivo do Windows ([c0a3f7e](https://github.com/ggfto/DroidDeck/commit/c0a3f7eb34a8cb650973053d1f6f7e18e66052dd))

### [1.4.0](https://github.com/ggfto/DroidDeck/compare/v1.3.1...v1.4.0) (2026-08-18)

#### Bug Fixes
* **mixer:** usa o enumerador injetado e preenche nome/icone nos dois caminhos ([ca977dc](https://github.com/ggfto/DroidDeck/commit/ca977dc3fc8073ab5e03b152ada6bbd3014dd707))
* **tests:** destrava a suite, que nao compilava ([12d5b73](https://github.com/ggfto/DroidDeck/commit/12d5b73ce2903cdf66816790047cc7d045517018))

#### Features
* **tuya:** botao reflete nivel e cor reais do aparelho ([3841b63](https://github.com/ggfto/DroidDeck/commit/3841b63ae2147d962cbf94484e8594ae946d8ef9))
* **tuya:** controla dispositivos Tuya/Smart Life pelo deck ([3574e5a](https://github.com/ggfto/DroidDeck/commit/3574e5a1944fb496b4b182aa1be510ed83cfc18a))

### [1.3.1](https://github.com/ggfto/DroidDeck/compare/v1.3.0...v1.3.1) (2026-08-04)

#### Bug Fixes
* **media:** serializa o acesso WinRT e adiciona timeout e disjuntor ([1f43be4](https://github.com/ggfto/DroidDeck/commit/1f43be43d3dea31073a2cfbc3d7023decc398d74))
* **mixer:** libera os objetos COM do NAudio a cada enumeracao ([72bd159](https://github.com/ggfto/DroidDeck/commit/72bd159e074cc72256ff6f67d315d6ab0feb0fad))
* **rpc:** descarta o CancellationTokenSource de leitura a cada reconexao ([506423e](https://github.com/ggfto/DroidDeck/commit/506423eb0811d479c64ac3cad4833d8729185085))
* **soundboard:** descarta o MMDevice do playback e da listagem de saidas ([8247ca5](https://github.com/ggfto/DroidDeck/commit/8247ca5d130a9caf6923a2d05f8185d31e4258d3))
* **ui:** descarta o bitmap do QR de pareamento ([030020c](https://github.com/ggfto/DroidDeck/commit/030020c904f82532f0fe14b5a7a454203ebf4493))

### [1.3.0](https://github.com/ggfto/DroidDeck/compare/v1.2.1...v1.3.0) (2026-07-21)

#### Features
* **soundboard:** adiciona soundboard (MyInstants + soundboard nativa do Discord) ([dee42e5](https://github.com/ggfto/DroidDeck/commit/dee42e531ca219930df8e57ccceee59ef3b8e43c))

### [1.2.1](https://github.com/ggfto/DroidDeck/compare/v1.2.0...v1.2.1) (2026-07-07)

#### Bug Fixes
* **app:** nao limpa o campo Secret ao salvar credenciais do Discord ([25a14d3](https://github.com/ggfto/DroidDeck/commit/25a14d33b5cd4bdfbac25a2fd824d69fcde9519c))
* **app:** tela de erro 401/403 oferece 'Refazer pareamento' (nao prende o usuario) ([d950ca6](https://github.com/ggfto/DroidDeck/commit/d950ca68d9df1de9450fa121913a94853b75531e))
* **discord:** reconexao automatica continua (watchdog) + serializa ConnectAsync ([f59ed2e](https://github.com/ggfto/DroidDeck/commit/f59ed2e5a776d19a36ac907d515315d260e33ad0))
* **discord:** renova o token OAuth2 via refresh_token (sem reautorizar toda semana) ([73c26fa](https://github.com/ggfto/DroidDeck/commit/73c26fada2d3bd77472b40c2608df4f80fec2757))
* **discord:** timeout do handshake 5s->10s (READY chegava tarde e falhava) ([492745a](https://github.com/ggfto/DroidDeck/commit/492745ac786ed34637cb4aa2e67d5a3f50f60f3a))
* **discord:** trata opcode do frame IPC (responde PONG, trata CLOSE) ([26a7c51](https://github.com/ggfto/DroidDeck/commit/26a7c5113fe99a559741e0017eeab061de10cee3))
* **ram:** libera ico/bitmap GDI, handles de Process e MMDeviceEnumerator no audio ([5512a2c](https://github.com/ggfto/DroidDeck/commit/5512a2cdb1ac082cb33db14da9523fcbdef40912))
* **robustez:** app - reconexao SignalR indefinida, leak de assinatura, mounted, discovery ([62900ab](https://github.com/ggfto/DroidDeck/commit/62900abdbff6294f9f1a5959bd0a6dbfc3cb4ed4))
* **robustez:** backend - discovery resiliente, mixer sem 500, OBS hello, limpeza ([38501ae](https://github.com/ggfto/DroidDeck/commit/38501ae4aad228392510e879581b41b7cb57f6d0))
* **security:** nao vaza a API key em log nem no dialogo de debug do app ([f5ca4ee](https://github.com/ggfto/DroidDeck/commit/f5ca4ee5b7340863aa65354f5fd45484af900802))
* **security:** restringe CORS a loopback/LAN e blinda /api/pairing/local-key contra fetch cross-site ([fce4172](https://github.com/ggfto/DroidDeck/commit/fce41725d6dc3d5051a63bded68850cc8384947a))
* **security:** valida profile.Id contra path traversal ([f98ce35](https://github.com/ggfto/DroidDeck/commit/f98ce354f1b86d95f1a1de04276eae95ad852e91))

#### Performance Improvements
* **ram:** cacheia nomes de instancia da GPU e libera counters no shutdown ([d7b612e](https://github.com/ggfto/DroidDeck/commit/d7b612eb09b923539049b1aaa7273314a16093f9))
* **ram:** so faz poll/broadcast com clientes conectados e mede midia a cada 3s ([24f4c67](https://github.com/ggfto/DroidDeck/commit/24f4c67b2cf6c1062d62027165ed91f829bdaeea))

### [1.2.0](https://github.com/ggfto/DroidDeck/compare/v1.1.0...v1.2.0) (2026-06-05)

#### Bug Fixes
* **media:** nao cachear o session manager WinRT (RPC_E_WRONG_THREAD) ([4ea7945](https://github.com/ggfto/DroidDeck/commit/4ea79456164e2fe0049576342e64cd7a7c3682be))

#### Features
* **media:** controle de midia no deck (play/pause, proxima, anterior, parar) ([2289b33](https://github.com/ggfto/DroidDeck/commit/2289b33fdab57b30050ba0c57324e74ca659d567))
* **media:** play/pause do deck reflete o estado (poller de midia ao vivo) ([3430093](https://github.com/ggfto/DroidDeck/commit/3430093e19550d3c935077220fb15012b216cbef))
* **obs:** controle do OBS via obs-websocket (cenas, gravação, stream) ([88ef320](https://github.com/ggfto/DroidDeck/commit/88ef3202eb963622c096464ff6adb30f5fdb0130))

### [1.1.0](https://github.com/ggfto/DroidDeck/compare/v1.0.0...v1.1.0) (2026-06-03)

#### Bug Fixes
* **backend:** em dev servir wwwroot do diretorio atual, nao a copia velha de bin/ ([fa5533f](https://github.com/ggfto/DroidDeck/commit/fa5533f15dcfcdbd6cd239dacef2391c6997b4fd))
* **web:** desliga service worker (sem cache velho no navegador) + titulo DroidDeck ([8a7dc6c](https://github.com/ggfto/DroidDeck/commit/8a7dc6cef5345710e4e8290000b9c16cff9ae0e0))

#### Features
* **audio:** junta saidas e entradas numa tela so (split deitado, empilhado em pe) ([76fca67](https://github.com/ggfto/DroidDeck/commit/76fca677e8f2da428a7be60822247713d31f0f35))
* **audio:** modo em pe vira scroll continuo (em vez de split 50/50) ([ddf4f15](https://github.com/ggfto/DroidDeck/commit/ddf4f15cbe0f71b42ff7fca293bed36ce728b63b))
* **discord:** config no web mais visivel (icone no topo) + largura desktop ([de20e73](https://github.com/ggfto/DroidDeck/commit/de20e731ab52c9327d96bb6101dd882f6dbab642))
* **discord:** tela de configuracao no app/web + aviso quando nao configurado ([06b03a5](https://github.com/ggfto/DroidDeck/commit/06b03a565c04e64dd3c2c7735b46965af4ce30a8))
