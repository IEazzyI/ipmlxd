# ipmlxd — Compiler Lab v5.0 (experimental)

Native LLVM, Clang and Mach-O LLD 19.1.7 for stock iOS ARM64 (iOS 16+). No JIT, compiler subprocesses or execution of generated code inside the lab.

## Verified device milestones
- Build #8: LLVM IR -> 512-byte Mach-O ARM64 object.
- Build #12: C17 -> 392-byte object.
- Build #13: C++17 -> 472 bytes, C++20 -> 376 bytes, and LLD linked two C objects into a 32,976-byte MH_EXECUTE on the user's iPhone 15 Pro Max.

## New UIKit experiment
1. On launch, if no SDK is installed, the app automatically tries the iPhoneOS 18.4 ZIP from resources.airnativeextensions.com (third-party, not Apple; no verified publisher signature or pinned digest). If download or validation fails, choose Import SDK to select an authorized ZIP or SDK folder from Files. A simulator SDK is not supported. The download can be cancelled. No URL entry is required. The automatic attempt is made once per app launch while no SDK is installed.
2. The app downloads with progress and cancellation, extracts ZIP32 stored/deflated archives into a private staging directory, checks CRCs, rejects escaping paths and unsafe symbolic links, and checks the expected SDK structure. ZIP limit: 512 MiB, extracted total: 1.5 GiB, individual entry: 128 MiB. The SDK can be at the archive root or one directory below. Structural and CRC checks are not authenticity checks: use only trusted SDK sources. The installed SDK remains in Application Support across in-place updates with the same app data container; deleting or reinstalling as a different app can remove it. The SDK is not bundled or distributed by this project.
3. Select UIKit, keep the example Objective-C source and tap Build IPA. Clang uses the SDK and bundled open-source Clang headers; LLD links UIKit/Foundation/libobjc/libSystem. The app writes a local Demo-unsigned.ipa with Payload/Demo.app/Demo and Info.plist.
4. Export the IPA, sign it with your normal authorized installation method, install, and check for the text "Built on iPhone!". The generated archive is not provisioned or distribution-signed. This whole new path requires device testing.

Projects saves named UIKit projects in Documents/Projects, including multiple flat .m and .h files and project.json settings. Files selects or adds sources, and Settings edits display name, bundle identifier, version and build number. Save a named project before closing the app. The internal executable and output archive remain Demo and Demo-unsigned.ipa. LLD mode now allocates equal height to both source editors. Existing IR/C/C++ modes remain freestanding, without SDK or C++ standard library support.

## Build
GitHub Actions compiles and caches LLVM/Clang/LLD before packaging. The lab IPA does not include Apple's SDK; only upstream Clang builtin headers are bundled. Swift, arbitrary project build settings, arbitrary build targets and signing/installation inside the lab are not implemented. Compile trusted inputs only. A successful CI build is not proof of the new SDK path or generated app execution.

## SDK archive tests
CI runs native macOS smoke tests for valid ZIPs, relative symlinks, traversal, escaping links, duplicates and corrupted compressed data. The new manager and UIKit build still require iPhone testing.

SDK setup displays a native progress bar when the server reports the archive size, received MiB, and an activity indicator during connection, unknown-size downloads, extraction and manual import. The progress panel hides when setup ends.

UIKit mode uses GNU C17 and Darwin cc1 compatibility options, including -fgnuc-version=4.2.1. Diagnostics include source paths and line/column. CI checks matching cc1 flags using the host Apple Clang and official SDK; embedded LLVM 19 and the imported SDK require a separate device test.

## Device milestone v4.4
The user reported successful local Objective-C compilation (26,968-byte object), UIKit linking (69,568-byte Mach-O), IPA packaging (70,735 bytes), external signing, installation and launch on the iPhone 15 Pro Max. The launched demo displayed Built on iPhone!.

## v5.0
Multiple .m translation units and local .h files, custom bundle metadata, persistent named projects, exportable last-build.txt even on failure. CI checks project staging and archive metadata with a mock compiler/linker; real multi-file linking requires a device test. Swift, debugging, custom icons and embedded signing remain future work.

## v5.5 Xcode source project import
Choose Projects > Import on iPhone. Select the folder containing the .xcodeproj and sources, a ZIP of that folder, or a public GitHub URL. The importer detects Swift and Objective-C independently of the open workspace. For Objective-C projects, the following limits apply. The importer reads project.pbxproj, uses the selected application target and copies Objective-C .m and local .h sources into a new ipmlxd project. Basic resolved app name, bundle ID, marketing version and build number are transferred when available. Source folders are flattened; duplicate basenames are rejected, and path-based imports may require edits. Simple synchronized filesystem groups are supported without custom exceptions. One .xcodeproj and one selected application target with main.m are required. No original Xcode scripts are executed. Swift, Objective-C++, C/C++ mixed targets, resources, storyboards, asset catalogs, dependencies, signing and arbitrary build settings are not reproduced. Imported sources may need manual adaptation before they build. This is source import, not Xcode build-system compatibility.

## v5.7 IDE tools (source implementation; device validation pending)
- Live lexical completion from keywords and bounded source scan; native clang-format for C/C++/Objective-C; project text search and heuristic function-definition lookup; error underlining and navigation from the most recent build log (not continuous semantic analysis).
- File navigator groups flat source/header files and bundle resources. Fold selected lines in a non-destructive read-only viewer. UIKit starter and counter templates have an interactive built-in preview, not arbitrary user-code execution.
- Public GitHub repository ZIP import (one supported Xcode project, no authentication, push, or Git client). Import local .m/.h dependencies in batches. No automatic dependency resolution or nested source folder support yet.
- UIKit project settings select Debug (-O0 + debug info) or Release (-O2), link an allowlist of Apple system frameworks, and package validated bundle resources. Test fixtures cover resource packaging and forwarding of configuration/frameworks to mock compiler/linker.
- Optional CPU/RAM monitor measures this process; CPU is relative to one core. It is not Instruments or a system-wide profiler.
- The existing Swift module integration remains experimental and is not a complete Swift application builder. In-app signing, install/run of generated code, LLDB, full live previews and automatic dependency resolution are not implemented in this version. Continue external signing/install of Objective-C IPAs.

## v0.6.3: experimental Live Preview and signing

- Preview renders a bounded set of literal UIKit declarations and properties in the current source file. It does not compile or execute user code, resolve arbitrary Auto Layout, interpret SwiftUI, or reproduce data-dependent layouts. The native controls are illustrative only.
- Import a password-protected PKCS#12 identity and an eligible mobile provisioning profile in Settings → Signing. The original blobs are stored in the app's device-only, unlocked Keychain. The password is requested for validation and for signing, never persisted. The signer stages credentials in a protected temporary directory and removes it after the operation.
- Build UIKit IPA first, then sign the generated single-app IPA with the pinned zsign and OpenSSL engines. The current project bundle ID, certificate membership, certificate/profile validity dates, device-distribution profile and minimal entitlements are checked. CMS signature integrity is checked, but Apple trust, revocation and device eligibility must still be checked by iOS. The signing extraction limit is 32 MiB total and 4 MiB per entry. No arbitrary third-party IPA signing or dylib injection is exposed.
- OTA installation: export the signed IPA, provide its HTTPS URL to export manifest.plist, place both on a trusted HTTPS server, and open the manifest URL from Settings. No automatic upload or private installation API. The system determines whether installation is allowed. No certificate or password is sent to a server by ipmlxd. Real device signing/install validation remains necessary.
- Signing engine pins: zhlynn/zsign 9299685bab7ef99827e06e5dfda93af747386590 (MIT), OpenSSL 67b5686b4419b4cb8caa502711c41815f5279751 (Apache-2.0). See bundled licenses. The build disables the desktop-only csreq inspection path and frees loaded signing keys after use.

## 0.3.0 Beta — Objective-C language tooling
- Native Clang syntax/semantic project checks, warnings, explicit semantic completion, project AST declaration index, individual Clang Fix-it hints, and optional debounced live checking. SDK header viewer is offline header documentation, not a full DocC browser.
- .m/.mm/.h/.hpp files, Objective-C++17 and libc++ (requires compatible imported device SDK), ARC toggle, warning presets, validated preprocessor macros. Local class/protocol/category templates and paired header/implementation navigation.
- Conservative in-memory object reuse for unchanged translation units and local headers/settings. AST rename is restricted to local automatic variables in valid .m files; macro cases and conflicts are refused; new source must pass Clang before applying. Full cross-file selector/class renaming and automatic dependency resolution are not provided.
- Device verification is required; host CI validates SDK flags and mock project staging but is not proof of native IDE operation on iPhone.

## 0.4.2 — Swift workspaces (experimental; device validation pending)
- Separate persistent Swift and SwiftUI workspaces with up to 32 flat Swift files, creation, import, editing and deletion. App.swift is the protected initial file. Whole-module frontend checks and object compilation, multi-file diagnostic navigation and lexical completion.
- Choose Swift 5/6 language mode, Debug/Release, object or unsigned IPA, and app metadata in Settings → Swift settings. SwiftUI defaults to IPA; Swift defaults to object. IPA requires a valid @main application entry point, a compatible imported SDK with Swift linker stubs, and iOS 17+. LLD and the shared IPA packager are used; Swift runtime libraries are expected from iOS. External signing is required; mixed-language projects, arbitrary macro plugins, named Swift project archives, in-app Swift signing and installation are not implemented. A successful host build is not proof of on-device Swift linking.

## 0.4.3 — Swift application integration (experimental)
- Swift workspaces now share the existing project-wide text search and heuristic definition navigation. Clean the Swift module cache from the unified tools menu.
- Swift IPA mode exposes the existing resource, app icon and system framework controls, using separate Swift settings. The existing native signing engine and HTTPS OTA manifest flow can be used with a locally generated Swift IPA. The same certificate/profile checks and installation restrictions apply; no device validation has been performed yet. The 0.4.2 external-signing-only limitation is superseded by this experimental integration.

## 0.4.4 — Swift project UI and source import
- Separate named Swift/SwiftUI projects with per-project compiler settings, draft switching, source ZIP export and bounded source-only ZIP import (including simple Xcode and package source archives). Import flattens unique Swift filenames, ignores Package.swift and Tests, never executes build phases or resolves dependencies. This is not full Xcode or SwiftPM support.
- Swift navigator, conservative brace indentation (not swift-format), and a literal SwiftUI static preview (Text, Button, TextField, Toggle, Label, Image; no source execution or layout fidelity). Native SourceKit, mixed language build and full SwiftPM remain unimplemented. Device validation pending.

## 0.4.5 — experimental mixed Swift / Objective-C compilation
Swift workspaces accept flat .swift, .m and .h files, including a manually managed Bridging.h for importing Objective-C declarations into Swift. Type checking checks Swift and each Objective-C unit; IPA builds combine native Swift and Clang objects via LLD. This is a one-way bridge (no generated Swift-to-Objective-C header), not arbitrary mixed Xcode target compatibility. Object-only builds still produce the Swift object only. Device verification pending.

## 0.4.6 — mixed-language generated headers and Swift Xcode target import
- Swift mixed builds request Demo-Swift.h from the frontend, then compile Objective-C against the staged header. Mixed checks emit a temporary module/header instead of a native object. Compiler support and device behavior require validation.
- Xcode source ZIP import uses the application target source membership (including simple synchronized groups), basic metadata, Swift language/optimization settings and a mapped bridging header. Source flattening, unsupported build phases, package dependencies and custom settings remain limitations. UIKit-only import is unchanged.
- SwiftUI simulated buttons provide local feedback on taps; no arbitrary Swift code or action closure is executed. This is not Xcode dynamic previews.

## 0.4.7 — native IDE tool integration (build pending)
- Optional bundled native SourceKit in-process client: explicit semantic completion and cursor information, using matching SDK/compiler args; falls back to existing lexical completion if absent. The full native compiler workflow attempts to cross-build SourceKit and official swift-format 604.0.0 and embeds separate ARM64 frameworks. A normal cached compiler-only build does not have these optional frameworks until a successful full native artifact is produced. IDE status is visible in Swift settings. No private/system SourceKit loading or downloaded executable libraries.
- Native swift-format is called through a narrow file-based C ABI when bundled; fallback remains basic indentation. The build of these new frameworks is not confirmed yet. SwiftPM target/dependency resolution is still separate work.

## 0.4.8 — local Swift package library modules
- Add/remove up to eight local source ZIP libraries from Swift settings. Each archive must contain one Package.swift and one pure-Swift Sources/Module directory; the manifest is not executed. Local module names and source sizes are validated, module imports determine build order, cycles fail, each module is emitted separately and its object is linked into the app. Type checks build temporary dependency modules without generating native dependency objects. Package sources persist with settings and project ZIPs.
- This is a bounded, manually managed Swift package importer/compiler, not full SwiftPM: remote version solving, Package.swift execution, binary targets, resource processing and plugins are not implemented. SourceKit does not yet resolve these local dependency modules. Full native IDE framework build remains unconfirmed.

## 0.4.9 — semantic navigation and stateful SwiftUI simulation
- SourceKit requests compile local package modules first, pass their module search path, and support local declaration jumps using UTF-8 offsets (fallback: existing lexical navigation). SourceKit framework build remains pending.
- SwiftUI preview simulates bounded literal @State values, integer +/- actions, Boolean toggles, text field bindings and label interpolation. It never invokes compiled Swift or arbitrary action closures; layout is approximate. A simple View file can be selected when previewing the App file.

## 0.4.10 — Swift package validation build fix
Use Objective-C message syntax for the pathExtension getter on an id-typed imported package filename. Preserve all 0.4.9 features and the native IDE build trigger. Native tool and device validation remain pending.

## 0.4.11 — experimental private ChatGPT MCP bridge
Settings > ChatGPT / MCP opens a foreground-only, explicitly authorized local project session. See [MCP setup](MCP/README.md). Relay and device code are included; the owner must run the relay, configure a private Secure MCP Tunnel and install the plugin. No public endpoint or arbitrary device control. Native tools are reused from pinned Build 43 instead of rebuilding Swift/LLVM.

## 0.5.0 · build 45 · development
Preview widths in points and light/dark controls, Release build with optional
password-confirmed signing, one-hour rolling CPU and resident memory samples
for the IDE process (CSV), and local Swift module usage checks before deletion.
Release changes the saved configuration. Recording starts a fresh session.
[Simulator diagnostics](Diagnostics/README.md) runs separately on macOS.

## 0.6.0 · build 46 · development
Swift settings now import public GitHub branches into a separate project.
The read-only AI integration can inspect the current Swift workspace when
project access is enabled. Package source bodies are omitted from metadata.

## 0.7.0 · build 47 · автономная диагностика

На iPhone откройте **Настройки → Диагностика → Полное тестирование**.
Оставьте приложение открытым. Кнопка остановки действует после текущего шага.
Проверки используют временный проект. Новая проверка заменяет предыдущий отчёт.

- Редактор проверяется на отдельном экземпляре. Тест нажимает кнопку скобки, заменяет выделение, сворачивает и разворачивает текст.
- Для UIKit проверяется текст, для SwiftUI — изменение счётчика после нажатия кнопки предпросмотра.
- Файлы, ZIP, форматирование, LLVM, C17, C++17/20, диагностика ошибки и линковка проверяются локально.
- С подходящими SDK доступны Objective-C++, UIKit IPA, Swift и SwiftUI IPA. Архив распаковывается, проверяются Info.plist и исполняемый файл ARM64.
- При наличии сертификата, профиля и SDK можно отдельно разрешить подпись тестовой UIKit IPA. Установка и запуск этой IPA не выполняются.

PASS означает успех отдельной проверки, FAIL — ошибку, SKIP — пропуск.
Кнопка «Поделиться ZIP» открывает системное меню. В ZIP входят summary.txt, report.json
и доступные снимки тестовых экранов. В отчёте есть длительность, процессорное время
и объём резидентной памяти процесса до и после шага. Это не пиковые значения.
После прерывания снова откройте диагностику и выберите «Прерванный тест».
Последний начатый шаг помогает локализовать сбой. Он не устанавливает причину
завершения процесса и не заменяет системный отчёт iOS о вылете.

## 0.7.2 · build 49
Настройки → Диагностика → Этапы 0–0.4.0 запускает 13 проверок от редактора до компиляции SwiftUI. Полное тестирование запускает 19 проверок, включая предпросмотр, упаковку IPA, необязательную подпись и ZIP. В report.json поле stage указывает этап проверки, а version — версию приложения.

## 0.7.6 · build 53 · Swift

В режиме Swift доступны main.swift с кодом верхнего уровня либо @main в другом файле.
Для смешанных проектов используйте Bridging.h с объявлениями C или Objective-C.
Для функций из .mm используйте extern "C" в реализации. Заголовки .hpp подключайте
из .mm. Demo-Swift.h генерируется при сборке. Сборка объектов теперь включает .m и .mm.

В настройках Swift откройте «Локальные Swift-пакеты». Из ZIP или публичной ветки,
тега или SHA GitHub можно загрузить несколько каталогов Sources/Module с Package.swift.
На устройстве порядок сборки определяется по import без исполнения манифестов.
Ограничения на один проект — 8 библиотек, суммарно 2 МиБ, 32 файла на модуль.
ZIP принимает до 120 записей. Имена файлов внутри модуля должны быть уникальными.

## 0.7.8 · build 55

Пользовательские проекты собираются на iPhone. Доступ к сети нужен только для
загрузки выбранных библиотек. ZIP можно импортировать без сети.
Поддерживаются статические объявления Package(targets: [.target(...)])
с path, sources, exclude. Тестовые цели пропускаются. Для старых архивов
с пустым манифестом или комментариями сохраняется поиск по Sources.
Ресурсы копируются с сохранением .lproj (до 48 файлов, всего 2 МиБ).
Связи определяются по import. С версии 0.4.10 поддерживается загрузка зависимостей при импорте.
Нет исполнения Package.swift, макросов, плагинов,
бинарных целей и полноценной обработки правил resources.
Диагностика → Этапы 0–0.4.0 включает проверку нестандартного пути,
фильтрации исходников и локализации в IPA.

## 0.4.10 · build 56

После подтверждения импортёр получает публичные зависимости вида
.package(url: "https://github.com/owner/repo.git", from: "1.2.0")
или exact. Подбирается старшая совместимая стабильная версия среди первых
100 тегов GitHub, включая vX.Y.Z. Для from верхняя граница — следующая
мажорная версия. Архив загружается по SHA коммита. Вложенные ограничения
проверяются с возвратом к предыдущим кандидатам. За импорт допускается
7 внешних пакетов, 16 попыток выбора, 24 запроса и 64 МиБ ответов.
Модули сохраняются вместе с проектом, повторная сборка не обращается к GitHub.
При совпадении имён с установленными модулями импорт отменяется.
Package.resolved, ветки во вложенных зависимостях, prerelease и реестры
не поддерживаются. Проверка Swift versions использует локальные тестовые ответы.


## 0.4.11 · build 57

В разделе «Локальные Swift-пакеты» выберите «Библиотека по URL» для
публичного репозитория GitHub или GitLab.com. Укажите HTTPS URL и одно
правило — branch main, revision с полным SHA из 40 символов, exact 1.2.0-rc.1
или from 1.0.0. При повторном импорте старой неуправляемой библиотеки
приложение покажет имена заменяемых модулей и запросит подтверждение.

В Package.swift доступны также "1.0.0"..<"2.0.0", "1.0.0"..."1.5.0",
.upToNextMinor(from: "1.2.0") и .upToNextMajor(from: "1.0.0").
Предварительные версии разрешены при явной предварительной границе.
Проверяется до 300 тегов на репозиторий в пределах общего лимита запросов.

Положите Package.resolved v2/v3 рядом с Package.swift в ZIP. Импортёр
использует зафиксированные SHA для поддерживаемых URL, недостающие
зависимости подбирает. Экспорт создаёт Package.resolved v2. Команда
«Обновить зависимости» повторяет подбор по исходным требованиям без
старых фиксаций. Точные версии и SHA сохраняются. Корневые файлы из ZIP
остаются локальными. Для обновления самого корневого модуля используйте
«Библиотека по URL». Удаление управляемого модуля отключает управление
группой. Существующие лимиты числа модулей и размера ZIP сохраняются.
Не поддерживаются частные серверы, произвольный Swift-код в манифестах,
макросы, плагины и бинарные цели.

## 0.4.12 · build 58

В разделе «Диагностика» выберите «Этапы 0–0.4.0». Одна серия включает 23
проверки, в том числе три новых. Тесты проверяют импорт, компиляцию и
упаковку. Они не устанавливают и не запускают полученные приложения.

- Static XCFramework выбирает тонкий статический срез iOS arm64, импортирует
  заголовок C в Swift и линкует библиотеку в IPA. Используйте .binaryTarget
  с локальным path внутри ZIP. Для статического Swift framework нужен
  совместимый arm64-apple-ios.swiftmodule. Динамические и универсальные
  библиотеки, URL бинарных целей и произвольные modulemap не поддерживаются.
- Swift macro and plugin проверяет ограниченную обработку исходников при
  импорте. Для ExpressionMacro поддерживается отдельный файл объявления
  публичного макроса без аргументов и литерал Int или Bool в теле expansion.
  Вызовы вида #answer() заменяются в исходниках для компиляции. Поддерживается
  одна форма BuildToolPlugin для копирования шаблона Swift из пакета, как
  в Tests/make-xcfixture.sh. Внешние исполняемые файлы не запускаются.
- Swift large package импортирует 400 файлов в 10 модулях. Сняты фиксированные
  ограничения в 8 модулей, 32 файла библиотеки и 96 аргументов компилятора.
  Для Swift ZIP остаются защитные пределы в 8192 записи, 64 МиБ архива,
  96 МиБ распакованных файлов, 40 МиБ настроек, 32 МиБ исходников библиотек
  и 24 МиБ ресурсов. Настройки сохраняются атомарно в Application Support,
  ранее записанные настройки читаются из UserDefaults до первого сохранения.

Обработка манифеста включает константы, объединение строк и массивов,
условия os(iOS) и arch(arm64), .define и SWIFT_PACKAGE. Поддерживается
подмножество Swift. Полноценного исполнения Package.swift, произвольных
SwiftSyntax-макросов или команд SwiftPM на устройстве нет.

## 0.4.13 · build 59

Импортируется дерево пакетов в одном ZIP с одним корневым Package.swift.
Для .package(path:) поддерживаются подпапки внутри пакета. Папки примеров
с собственным манифестом без ссылки из основного пакета пропускаются.
Package.resolved читается в форматах 1–3, экспортируется в формате 2.

Для .binaryTarget доступны локальный путь и HTTPS ZIP на GitHub или GitLab.com
с проверкой SHA-256 перед распаковкой. Выбирается срез iOS arm64, в том числе
из универсального файла FAT. Динамический framework должен иметь Info.plist
и имя загрузки @rpath/Имя.framework/Имя. Поддерживаются заголовки C или
совместимый arm64-apple-ios.swiftmodule. Двоичный файл и ресурсы сохраняются
в Payload/Demo.app/Frameworks. При установке потребуется подпись вложенного
framework вместе с приложением.

В серии 0–0.4.0 теперь 25 тестов. Новые проверки используют локальную копию
бинарного архива, подменённый архив и построение IPA с проверкой путей
загрузки. Запуск приложения после подписания и сетевой импорт проверяются отдельно.

## 0.4.14 · build 60

Импортёр учитывает явные зависимости целей, условия iOS и Debug/Release,
linkedFramework и linkedLibrary, сохраняет структуру .copy и локализацию .process.
Отдельные цели C, C++, Objective-C и Objective-C++ собираются встроенным Clang.
Публичные .h из include или publicHeadersPath образуют автоматически созданную
карту модуля. Поддерживаются define и headerSearchPath внутри цели.

Ограничения этой реализации — собственные module.modulemap, смешивание Swift
и C в одной цели, сопоставление продуктов с другими именами модулей,
выполнение произвольного Package.swift, плагинов и макросов SwiftSyntax.
Сборка и тесты этой редакции пока не запускались.

## Этап 0.4.0 — изменения после сборки 62

В исходниках добавлены следующие возможности. Сборка и проверка на устройстве отложены.

- Импорт Swift-проекта читает ссылки на пакеты из выбранной цели Xcode. Для локального пакета нужна папка внутри архива. Для GitHub и GitLab.com используются ограничения версий, ветки, ревизии и доступный Package.resolved из project.xcworkspace или корня проекта. Загрузка выполняется после подтверждения в приложении.
- Менеджер пакетов сопоставляет имя библиотечного продукта с одной или несколькими целями. Для зависимостей .product учитывается имя пакета. При обновлении сохраняются требования к продуктам.
- В списках манифеста поддерживаются append, append(contentsOf:) и +=. Для package.targets, package.dependencies и package.products доступны изменения после инициализации.
- Локальный обработчик BuildToolPlugin распознаёт последовательности команд копирования из каталога пакета и цели. Входы и выходы задаются через let. Допускаются исходники Swift, нативные исходники, заголовки и ресурсы.
- Обработчик ExpressionMacro поддерживает некоторые формы с одним аргументом, включая возврат аргумента, его описания и пары из значения и текста. Объявление макроса должно быть в отдельном файле.
- В IPA переносятся поддерживаемые ресурсы из PBXResourcesBuildPhase и синхронизированных папок, включая локализованные строки и обычные PNG/JPEG из imageset. Не поддерживаются компиляция storyboard, векторные наборы и все вариации каталога.

Ограничение исполнения сохраняется. Встроенный адаптер Swift вызывает performFrontend. В проекте нет среды для общего исполнения Swift-манифестов, SwiftSyntax и команд внешних инструментов. Произвольные скрипты из импортированного проекта не запускаются.

### Выбор цели iOS и удаление проектов

В разделе «Проекты» кнопка «Удалить проект» открывает общий список. Подтверждение удаляет локальную копию вместе с её настройками. Исходный ZIP остаётся на месте.

При импорте через меню приложения из одного .xcodeproj с несколькими целями iOS выберите нужную цель. Для Fruta начните с Fruta iOS. Fruta iOS All требует дополнительных возможностей Apple. Импорт основной цели не включает сборку связанных виджетов, App Clip и macOS. В Swift поддерживаются имена с плюсом и условия компиляции Debug и Release.

В проекте нет фиксированной квоты на число файлов, размер отдельного ресурса или их суммарный объём. Импорт и экспорт поддерживают ZIP64. При распаковке проверяются пути, целостность данных и доступное место. Размер проекта на практике ограничивают свободное место и память процесса iOS. В частности, настройки проекта содержат ресурсы в Base64.

### 0.4.19 · проверка реального проекта

В разделе «Настройки → Диагностика → Проверить проект Xcode из ZIP» выберите архив и нужную цель iOS. Проверка создаёт временный проект, собирает неподписанный IPA и проверяет Info.plist и исполняемый файл ARM64. Временные файлы удаляются. Запуск приложения и проверка экрана требуют установки. Пакеты с внешними зависимостями разрешайте через обычный импорт.

Повторный импорт загружает пространства имён изображений, статические вызовы Color("имя-цвета") и готовый Assets.car рядом с каталогом. Для Main.storyboard можно положить готовый Main.storyboardc рядом с ним. Исходный XML не компилируется. Поддержка SwiftPM расширена для нескольких объявлений expression-макросов в одном файле и для путей плагинов через промежуточные переменные. Произвольные программы из пакетов по-прежнему не запускаются.

### 0.4.20 · локальная обработка интерфейсов и пакетов

При повторном импорте Swift-проекта готовый storyboardc имеет приоритет. Для XML без готовой копии импортёр создаёт IPMStoryboard.swift. На этапе сборки прямые вызовы вида `UIStoryboard(name: "Main", bundle: nil)` для преобразованных сцен обращаются к этому коду. Поддерживаются начальная сцена и поиск по идентификатору, обычный UIViewController, вложенные представления, текст, кнопки, изображения, часть цветов, событий и ограничений Auto Layout. Доступны простые подключённые свойства с Objective-C setter. Контроллеры должны поддерживать инициализацию без аргументов. Автозапуск из Info.plist и загрузка через init(coder:) требуют готового storyboardc. Для неподдерживаемых связей, переходов и контейнеров проверьте замечания при импорте. Это подмножество возможностей Interface Builder.

Диагностика ZIP разрешает зависимости SwiftPM во временной копии. Для удалённых пакетов запрашивается подтверждение загрузки. Добавлены последовательные операции копирования через ранее созданный выход и вложенные вызовы поддерживаемых макросов. Произвольные SwiftSyntax-плагины и внешние инструменты не исполняются.

### 0.4.21 · Storyboard для Swift

Повторный импорт преобразует обычные контроллеры UIKit, контейнеры навигации и вкладок, rootViewController и viewControllers, вложенные UIStackView и простые переходы show, showDetail, push и modal с кнопок и некоторых других элементов. Вызовы shouldPerformSegue и prepare выполняются перед переходом. Для стандартного SceneDelegate.swift с пустой настройкой окна и именем сцены из Info.plist или настроек проекта точка входа добавляется только во временную копию при компиляции.

Auto Layout учитывает ограничения для полей, базовых линий, safe area, contentLayoutGuide и frameLayoutGuide, приоритеты растяжения и сжатия, IBOutlet для ограничений, изменения констант и включение ограничений по widthClass и heightClass. Требуется iOS 17. Прототипы ячеек, статические ячейки, произвольные segue и смена состава представлений по классам размеров не конвертируются. Готовый storyboardc остаётся приоритетным. Проверка сборки включает генерацию Swift и проверку типов для iOS, но не запуск экранов на устройстве.

### 0.4.22 · импорт ресурсов и интерфейсов

Повторно импортируйте проект для обновления сгенерированного Swift. Добавлены статические секции и строки таблиц, прототипы с reuseIdentifier для стандартных таблиц и коллекций, собственные классы ячеек с программной инициализацией, пользовательские переходы с кнопок через UIStoryboardSegue.perform(). Маски subviews переключают видимость и связанные ограничения. Исключённые элементы остаются в иерархии. Специальные подклассы списков и загрузка через init(coder:) требуют готовых ресурсов.

Добавлены составные условия os, arch, compiler и targetEnvironment в манифестах, отрицательные целые и десятичные литералы в expression-макросах, синтаксис .init для команд копирования. Пакетные скрипты не исполняются. Для PDF используется первая страница, для шаблонов символов — контур Regular-M. SVG поддерживает одноцветные залитые пути M/L/H/V/C/Q/Z без вложенных трансформаций. Экспорт в PNG не сохраняет векторное масштабирование, палитры и все варианты оформления.
