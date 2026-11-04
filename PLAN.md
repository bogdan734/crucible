# Crucible — мастер-план

**04.11.2026.** Исследование: [docs/research/2026-11-04-prior-art.md](docs/research/2026-11-04-prior-art.md) — рынок, open source, лицензии, замеры этого Mac. План держит контракты, а не код. S0 и S1 расписаны до сигнатур и тестов. Остальные срезы — каркас (цель, состав, ворота). Их задачи пишутся сюда же при старте среза, после сверки эталонов.

## Цель

Личное Mac-приложение — инженерная песочница, где реализм доказан проверками, а не обещан. Что в ней будет:
- аэротруба для машин, крыльев и любых форм с живым потоком;
- жидкости и тепло: вода, масла, волны, радиатор;
- двигатель, настраиваемый до каждой детали, со стендом и звуком;
- машина целиком: разгон, тормоза, круг, езда;
- ракета: двигатель, полёт, орбита (владелец, 04.11);
- дрон: винты, моторы, батареи, автопилот, навигация;
- химия: горение, равновесие, свойства, молекулы;
- прочность деталей;
- процессоры и чипы, вплоть до своих ИИ-ускорителей.

Готовые пресеты. Чат-помощник по словам меняет любой параметр («степень сжатия 11,5», «наддув 1,2 бара»), объясняет, запускает расчёты и сравнивает их.

## Архитектура

```
 CrucibleApp (SwiftUI)       Assistant (LLMProvider + инструменты)       CLI `crucible`
        │ Command                     │ Command                              │ Command
        └───────────────────────────▶ ProjectStore ◀──────────────────────────┘
                              отмена · журнал · единицы и диапазоны
                                       │ ModelGraph + ComponentRegistry
                                       ▼
                      RunService (кэш по хешу модели, режиму, версии)
                                       │ Simulation
        ┌─────────┬─────────┬──────────┼───────────┬──────────┬──────────────┐
      Flow     Engine    Vehicle   Structure    Circuit    Audio    Chem ─▶ Sidecar (Python)
        └── Geometry (SDF → вокселы) · CrucibleGPU (Metal, кэш шейдеров, бюджет памяти)
```

Пять опор:
1. **Одна схема параметров.** Деталь — это компонент с типизированными параметрами `ParameterSpec`. У каждого параметра есть:
   - область: число с размерностью, целое, выбор или флаг;
   - жёсткий и обычный диапазоны, значение по умолчанию;
   - имена ru/uk/en, описание, группа;
   - уровень «новичок / инженер / эксперт» и источник.

   От этой схемы работают инспектор, чат, пресеты, CLI и поиск ⌘K. Заменить деталь другой — тоже команда.
2. **Одна дорога изменений.** Любая правка — это `Command` через `ProjectStore.apply`. Там отмена, журнал (кто правил: я, чат, пресет, CLI) и проверка единиц и диапазонов. Чат не пишет файлов и не трогает модель мимо команд.
3. **Лестница точности.** У каждой физики есть режимы `look / work / fine / reference`, от секунд до часов (для трубы — бриф, §3). Интерфейс показывает погрешность режима, замеренную проверками.
4. **Свой GPU-код на Metal.** Это LBM, вокселизация, МКЭ и рендер.
   - Вычисления в FP32, хранение в FP16, суммы досчитываются на CPU в FP64: у GPU Apple нет FP64.
   - Шейдеры компилируются из исходников во время работы. Так `swift build` и `swift test` работают без Xcode-проекта, а SDF-формы собираются в шейдер на лету.
5. **Форма — это SDF-граф.** В нём примитивы, булевы операции со сглаживанием, генераторы (крыло NACA, тело Ахмеда, кузов) и импорт STL/OBJ/USDZ. SDF сразу даёт вокселы для LBM и МКЭ, а также расстояния до стенки для точных граничных условий.

Модули (цели SwiftPM):
- `CrucibleCore`: единицы, схема, граф, команды, хранилище, документ, поиск, `Simulation`/`RunService`, `Fidelity`; зависит только от Foundation.
- `CrucibleGPU`: Metal-контекст, кэш пайплайнов, бюджет памяти.
- Физика, каждый модуль в своём срезе: `CrucibleGeometry`, `CrucibleFlow`, `CrucibleEngine`, `CrucibleVehicle`, `CrucibleStructure`, `CrucibleCircuit`, `CrucibleChem`, `CrucibleAudio`.
- `CrucibleAssistant`: провайдеры, инструменты, промпт, набор проверки.
- `CrucibleUI`: экраны и их модели, тестируются без окна.
- `CrucibleApp`: тонкий вход. `crucible`: CLI (validate, run, sweep).

## Глобальные ограничения

- macOS 26+, только Apple Silicon; Swift 6 со строгой конкурентностью, SwiftPM. Сторонние Swift-пакеты — только официальные (MCP SDK, mlx-swift) и только когда их требует срез.
- Python-сайдкар необязателен и изолирован (`Sidecar/`, версии закреплены). Без него приложение работает, а химпанель прямо пишет, что выключена.
- Память: LBM по умолчанию ≤ 17 ГБ (настройка), локальная LLM ≤ 3 ГБ, всё вместе — в рабочем наборе GPU 30,15 ГБ. Перед тяжёлым прогоном — `memory_pressure`.
- Реализм: каждый физический модуль выходит вместе с проверками и допусками (`Validation/`). Эталоны берутся из первоисточников при старте среза, со ссылкой и датой. Калибруем на одном наборе, проверяем на другом.
- Лицензии: код FluidX3D и Orchard Flow не копируем, алгоритмы — по статьям. GPL/LGPL — только отдельным процессом.
- Химия: горение, равновесие, свойства, молекулы, процессы. Путей синтеза оружия, взрывчатых и наркотиков нет ни в помощнике, ни в пресетах.
- Объём техники (владелец, 04.11): наземная техника любого назначения, ракеты, дроны; самолётов и судов нет, морское — только ракеты. Навигация (GNSS/INS, автопилот, полёт по точкам) есть. Не делаем (решение 04.11): боевую часть, зоны поражения и силу взрыва, наведение на цель.
- Скачивания (пакеты Python, геометрии DrivAerML, модели) — только после «да» владельца, с размером и источником.
- Задача: падающий тест → код → `scripts/check` → коммит.
- Визуальный уровень «дорого»: тёмный инженерный интерфейс, перцептивные шкалы цвета, проверка скриншотами.

## Отвергнутые варианты

| Вариант | Почему нет |
|---|---|
| FluidX3D как движок | OpenCL на macOS устарел; автор сам пишет, что macOS поддержан ограниченно; лицензия только некоммерческая; монолит C++. Остаётся образцом и внешней сверкой |
| OpenFOAM внутри | сетка плюс CPU: минуты и часы, не песочница; GPL. Остаётся внешней сверкой |
| Taichi, Genesis | Python-рантайм; Taichi застрял на Python ≤ 3.10; у Genesis macOS не подтверждён |
| Unity, Unreal, Godot | не нативный Mac-интерфейс, игровая физика, лишний рантайм |
| Electron или веб | нужно Mac-приложение; WebGPU беднее Metal |
| Project Chrono | тяжёлая сборка C++, arm64 не проверен; своей модели на 14 степеней свободы хватает |
| ngspice внутри | autotools без Homebrew, LGPL-части; своего MNA хватает, ngspice — потом для сверки |
| OCCT и B-rep в основе | огромный C++, CAD не нужен, SDF проще для вокселов; STEP — позже через OCCTSwift |
| Тетраэдральный МКЭ | надёжная тетраэдральная сетка — отдельная беда (TetGen под AGPL); вокселы на той же SDF-сетке |
| OpenModelica, ModelingToolkit | готовых сборок под Mac нет, Julia не установлена |
| Локальная MLX по умолчанию | лимит 3 ГБ режет качество; провайдер переключаемый, выбор отложен (решение 04.11) |
| Xcode-проект | циклу «тест → код» нужны `swift build/test`; .app собирается скриптом |
| Отдельная спецификация | правило владельца: бриф плюс план |

## Срезы

| Срез | Что получаешь | Ворота | ≈ задач |
|---|---|---|---|
| S0 Фундамент | окно, проект, инспектор с единицами, ⌘K, отмена | тесты; .app открывает и сохраняет | 9 |
| S1 Ядро LBM | живая труба на простых формах | Ghia, Шефер–Турек; ≥ 2 500 MLUPs/с | 10 |
| S2 Формы и живая труба | свои формы, крылья, кузова, сравнение | Ahmed, NACA 0012 | 10 |
| S3 Чат v1 | правки словами, запуск, объяснения | ≥ 90 % на скрытом наборе | 8 |
| S4 Двигатель: цикл и стенд | собрать мотор, кривые, p-V | Отто; паспорта ±10/15 % | 9 |
| S5 Газообмен, наддув, детонация | фазы, трубы, турбо, стук | Сод, Гельмгольц | 9 |
| S6 Машина | разгон, тормоза, круг | замеры ±10 % | 7 |
| S7 Точность аэро | стеночная модель, уточнение сетки | Ahmed ±8 %, DrivAerML | 8 |
| S8 Жидкости и тепло | вода, масла, волны, радиатор | плотина, de Vahl Davis | 9 |
| S9 Химлаборатория | пламя, равновесие, вещества, молекулы | GRI-Mech 3.0, IAPWS | 7 |
| S10 Прочность | напряжения, запас прочности | консоль, Кирш | 7 |
| S11 Процессоры и чипы | логика, свой RISC-V, ИИ-ускоритель, синтез, нагрев | riscv-tests, roofline | 10 |
| S12 Звук и езда | голос мотора, езда по трассам | частота вспышек, 120 к/с | 9 |
| S13 Перебор и оптимизация | «найди лучшее», быстрые модели, советы чата | тестовые функции, ≥ 80 % | 8 |
| S14 Ракеты | двигатель на твёрдом и жидком топливе, полёт, ступени, парашют, орбита | ThrustCurve ±3 %, Циолковский ±0,5 %, публичные полёты ±10 % | 10 |
| S15 Сжимаемый поток | сверхзвук: ударные волны, сопла, обтекание ракеты на M 0,3–5 | косой скачок, сфера Cd(M), сопло | 9 |
| S16 Дроны | коптеры и самолётного типа, автопилот, навигация, миссии | UIUC Propeller Data, время полёта | 10 |

Ракеты (S14) можно вести сразу после S6: им нужны те же твёрдое тело, атмосфера и термодинамика. Сверхзвук (S15) идёт после S14, пока коэффициенты берутся из формул.

Вехи: после S2 — аэротруба-песочница; S3 — правки словами; S6 — своя машина со своим мотором; S8 — жидкости и тепло; S11 — химия, прочность, электроника; S13 — звук, езда, оптимизатор.

## S0. Фундамент

Цель: пустое, но настоящее приложение. Ворота: `scripts/check` зелёный; `.app` создаёт, сохраняет и открывает проект; правка «2 бар» в инспекторе проходит и отменяется.

**Статус: готово 04.11.** 101 тест, `scripts/check` зелёный, `scripts/bundle` собирает `.build/Crucible.app`; приложение открывает проект, рисует сцену на Metal и показывает инспектор (снимок окна есть). Не проверено руками в самом приложении: ввод в поле и ⌘S (у меня нет доступа к управлению окном); логику держат `InspectorModelTests`, `ProjectStoreTests`, `ProjectPackageTests`. Отличия от контрактов ниже:
- T0.2: `StringID` — общий протокол `ParamKey` и `ComponentID` (JSON-строка и ключ объекта); `ParamDomain.check` → `ValueCheck`, `choiceID(for:)`; реестр проверяет и единицу показа.
- T0.3: добавлены `ModelGraph.value(of:key:registry:)`, `freshID(prefix:)`, `converting(_:toKind:registry:)`; `add` и `replace` заполняют значения по умолчанию; `replace` держит id и родителя (`replacementMismatch`); `Warning { component, key, typical }`.
- T0.4: `ProjectStore.undoManager` связывает хранилище с отменой окна; отмену вызывает менеджер, не `undo()`.
- T0.6: транслитерация отложена до первой реальной нужды.
- T0.7: `GPUContext.library(source:)` открыт; `defaultBudget(cap:headroom:)`.
- T0.8: `ProjectDocument` лежит в `CrucibleUI` и создаётся с любого потока (SwiftUI зовёт `newDocument` с фоновой очереди и падал на `assumeIsolated`), `store` строится лениво на главном потоке; `InspectorModel.Row` получил `editText`, `Control.choice(_, selected:)`; `ViewportRenderer.snapshot` рисует вне экрана для тестов и будущего экспорта кадра.
- T0.9: CLI умеет `version` и `new <путь>`; запуск без документа показывает системную панель «Открыть».

**T0.1 Каркас и единицы.** `Package.swift`, `scripts/check` (`swift build && swift test`), `.gitignore`, `README.md`, `Sources/CrucibleCore/Units/{Dimension,Quantity,UnitCatalog,UnitParser,UnitFormatter}.swift`. 
- `struct Dimension: Hashable, Codable, Sendable`: 7 показателей СИ, `*`, `/`, константы `.length`, `.pressure`, `.power`, `.angularVelocity`, …
- `struct Quantity: Hashable, Codable, Sendable { var si: Double; var dimension: Dimension }`; `struct UnitSymbol: Hashable, Codable, Sendable { let id: String }`
- `enum UnitParser { static func parse(_ text: String, expecting: Dimension, defaultUnit: UnitSymbol?) throws(UnitError) -> Quantity }`; `enum UnitError: Error, Equatable { case empty, invalidNumber(String), missingUnit(expected: Dimension), unknownUnit(String), dimensionMismatch(expected: Dimension, got: Dimension) }`; `enum Lang { ru, uk, en }` лежит в `Sources/CrucibleCore/Lang.swift`
- `struct UnitFormatter: Sendable { var lang: Lang; func string(_ q: Quantity, in unit: UnitSymbol, digits: Int) -> String }`; `UnitFormatterTests`: `dropsTrailingZerosAndLocalizesLabel` · `convertsOffsetUnits`.
- `UnitParserTests`: `barToPascal` «2 бар» → 200 000 Па · `metricHorsepower` «300 л.с.» → 220 649,6 Вт · `mechanicalHorsepower` «300 hp» → 223 710,0 Вт · `commaDecimal` «5,5 мм» → 0,0055 м · `celsius` «95 °C» → 368,15 K · `rpm` «3000 об/мин» → 314,159 рад/с · `bareNumberUsesDefaultUnit` «1,2» с единицей «бар» → 120 000 Па · `mismatchThrows` «300 л.с.» как длина → `.dimensionMismatch`.
- Проверка: `scripts/check`

**T0.2 Схема и реестр.** `Sources/CrucibleCore/Schema/{ParamKey,ParamDomain,ParamValue,ParameterSpec,PortSpec,ComponentSpec,ComponentRegistry,SchemaError}.swift`; `enum Level { novice, engineer, expert }`, `struct ChoiceOption { id: String; names: [Lang: [String]] }`
- `enum ParamDomain: Sendable { case number(dimension: Dimension, display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>), integer(ClosedRange<Int>), choice([ChoiceOption]), flag }`
- `enum ParamValue: Hashable, Codable, Sendable { case number(Double), integer(Int), choice(String), flag(Bool) }`; числа хранятся в СИ.
- `struct ParameterSpec: Sendable { key: ParamKey; domain: ParamDomain; defaultValue: ParamValue; names: [Lang: [String]]; doc: [Lang: String]; group: String; level: Level; source: String? }`
- `enum PortKind: String, Codable, Sendable { case shaft, fluid, electric, thermal, mount }`; `struct ComponentSpec: Sendable { kind: String; names: [Lang: String]; parameters: [ParameterSpec]; ports: [PortSpec] }`
- `struct ComponentRegistry: Sendable { mutating func register(_ s: ComponentSpec) throws(SchemaError); func spec(_ kind: String) -> ComponentSpec? }`
- `SchemaTests`: `duplicateKindThrows` · `defaultOutsideHardThrows` · `typicalOutsideHardThrows` · `choiceDefaultMustBeOption`.
- Проверка: `swift test --filter SchemaTests`

**T0.3 Граф и команды.** `Sources/CrucibleCore/Model/{ComponentID,Component,Connection,ModelGraph,Command,ModelError,Warning}.swift`; `struct PortRef: Hashable, Codable, Sendable { component: ComponentID; port: String }`
- `struct Component: Codable, Sendable, Identifiable { id: ComponentID; kind: String; name: String; parent: ComponentID?; values: [ParamKey: ParamValue] }`. Если ключа нет, берётся значение по умолчанию. Ссылка в чате: `engine.compressionRatio`.
- `enum Command: Codable, Sendable { case set(ComponentID, ParamKey, ParamValue), add(Component), remove(ComponentID), replace(ComponentID, with: Component), connect(PortRef, PortRef), disconnect(PortRef, PortRef), rename(ComponentID, String), batch([Command]) }`
- `extension ModelGraph { func applying(_ c: Command, registry: ComponentRegistry) throws(ModelError) -> Applied }`; `struct Applied { graph: ModelGraph; inverse: Command; warnings: [Warning] }`
- `ModelGraphTests`: `setThenInverseRestores` · `outOfHardRangeThrowsWithAllowed` (ошибка называет диапазон) · `outsideTypicalWarns` · `unknownChoiceThrowsWithOptions` · `replaceKeepsMatchingKeys` · `removeInverseRestoresConnections` · `connectKindMismatchThrows` (shaft↔fluid) · `batchIsAtomic` (вторая команда падает → граф прежний).
- Проверка: `swift test --filter ModelGraphTests`

**T0.4 Хранилище, отмена, журнал.** `Sources/CrucibleCore/Store/{ProjectStore,JournalEntry,Origin}.swift`
- `@MainActor @Observable final class ProjectStore { private(set) var graph: ModelGraph; private(set) var journal: [JournalEntry]; func apply(_ c: Command, origin: Origin) throws(ModelError) -> [Warning]; func undo() -> Bool; func redo() -> Bool }`
- `enum Origin: Codable, Sendable { case user, assistant(turn: UUID), preset(String), cli }`
- `ProjectStoreTests`: `undoRedoRoundTrip` · `newApplyClearsRedo` · `journalKeepsOrigin` · `assistantBatchUndoesInOneStep`.
- Проверка: `swift test --filter ProjectStoreTests`

**T0.5 Файл проекта.** `Sources/CrucibleCore/Document/{ProjectPackage,DocumentError}.swift`. Пакет `*.crucible/` содержит `model.json`, `journal.jsonl` и `runs/`.
- `enum ProjectPackage { static func read(_ w: FileWrapper) throws(DocumentError) -> (ModelGraph, [JournalEntry]); static func write(_ g: ModelGraph, _ j: [JournalEntry]) throws -> FileWrapper }`; `formatVersion = 1`
- `ProjectPackageTests`: `roundTripEqual` · `futureVersionThrows` (`.unsupportedVersion(found:)`) · `stableBytes` (два сохранения побайтно одинаковы, ключи отсортированы).
- Проверка: `swift test --filter ProjectPackageTests`

**T0.6 Поиск параметров для ⌘K и чата.** `Sources/CrucibleCore/Search/{ParameterIndex,TextNormalizer}.swift`
- `struct ParameterIndex: Sendable { init(registry: ComponentRegistry, graph: ModelGraph); func search(_ q: String, preferring: ComponentID?, limit: Int) -> [ParamHit] }`; `struct ParamHit: Sendable { component: ComponentID; key: ParamKey; score: Double }`
- Нормализация: регистр, ё→е, і/ї/и, транслит лат↔кир, опечатки (Дамерау–Левенштейн ≤ 2 на слово).
- `ParameterIndexTests`: `russianAlias` «степень сжатия» · `ukrainianAlias` «ступінь стиснення» · `englishAlias` «compression ratio» · `typoTolerant` «степерь сжатя» · `prefersSelectedComponent`.
- Проверка: `swift test --filter ParameterIndexTests`

**T0.7 GPU-основа.** `Sources/CrucibleGPU/{GPUContext,PipelineCache,GPUBudget}.swift`
- `final class GPUContext: @unchecked Sendable { let device: MTLDevice; let queue: MTLCommandQueue; func pipeline(_ function: String, source: String) throws -> MTLComputePipelineState }`; кэш по хешу исходника.
- `struct GPUBudget: Sendable { let capBytes: Int; private(set) var reserved: Int; mutating func reserve(_ bytes: Int) throws(BudgetError) }`; `BudgetError.exceedsCap(requested:available:)`. По умолчанию cap = min(17 ГБ, `recommendedMaxWorkingSetSize` − 4 ГБ).
- `GPUContextTests` (`.serialized`): `compilesAndRunsAddOne` (1 млн float, к каждому +1) · `pipelineCacheHits` · `budgetRejectsOverCap`.
- Проверка: `swift test --filter GPUContextTests`

**T0.8 Оболочка приложения и первые виды деталей.**
- Файлы: `Sources/CrucibleApp/CrucibleApp.swift` (`DocumentGroup`, `ProjectDocument: ReferenceFileDocument`); `Sources/CrucibleUI/{MainWindow,ComponentTree,Inspector/InspectorModel,Inspector/InspectorView,Palette/CommandPalette,Viewport/ViewportView,Viewport/OrbitCamera}.swift`; `Sources/CrucibleFlow/FlowKinds.swift` — виды `wind_tunnel` (скорость, температура, давление) и `primitive` (сфера, цилиндр или коробка; размеры; положение), пока только схема, расчёт в S1.
- `@MainActor final class InspectorModel { func rows(for: ComponentID, level: Level) -> [ParamRow]; func commit(_ text: String, row: ParamRow) -> CommitResult }`. Разбор через `UnitParser` или имена вариантов, затем `ProjectStore.apply(.user)`.
- Вьюпорт: `MTKView` — сетка пола, оси, орбита, сдвиг, зум, затенённый примитив.
- `InspectorModelTests`: `showsDisplayUnit` (30 м/с → «108 км/ч») · `commitParsesUnits` («150 кПа» → `.number(150 000)`) · `commitErrorKeepsValue` · `choiceByAlias` («цилиндр») · `levelFiltersRows`; `OrbitCameraTests/orbitKeepsDistance`.
- Проверка: `swift test --filter "InspectorModelTests|OrbitCameraTests"`

**T0.9 Сборка .app и CLI.** `scripts/bundle` собирает `.build/Crucible.app`: Info.plist с id `local.jabko.crucible`, тип документа `local.jabko.crucible.project`, пакет `.crucible`, подпись ad-hoc. `Sources/crucible/main.swift` пока умеет только `crucible version`.
- Проверка: `scripts/check && scripts/bundle && open .build/Crucible.app`. Дальше руками: новый проект → правка → сохранить → открыть заново; скриншот в отчёт.

## S1. Поток: ядро LBM

Цель: свой решатель D3Q19 на Metal, проверенный эталонами, и живая труба для простых форм. Ворота: `crucible validate --suite quick` и `--suite full` зелёные; `--suite perf` ≥ 2 500 MLUPs/с на 256³ (оценка 3 000–3 500); скриншот вихревой дорожки за цилиндром.

**Статус: готово 04.11.** 131 тест; `scripts/check` гоняет и быстрый набор. Замеры `crucible validate` на M3 Max:
- скорость 3 384 MLUPs/с на 256³ (FP16S, TRT, LES) — около 260 ГБ/с, упор в память;
- Пуазейль и Куэтт 0,05 %; каверна Re 100 против Ghia 0,5 % от скорости крышки; Тейлор–Грин 0,2 %;
- цилиндр DFG Re 20 (D = 20): cD +2,5 %, Δp −2,1 %; Re 100 (D = 32): St −0,2 %, max cD +2,3 %, max cL +1,5 %;
- сфера Re 50 (D = 16): +4,6 % к кривой Клифта (+7 % к Шиллеру–Науману);
- набор `accuracy` красный: сфера Re 200 +12 %, сила колеблется; на D = 16 погранслой ≈ 1 ячейка — задача S7.

Отличия от контрактов:
- T1.3: `LBMSolver(context:grid:storage:settings:budget:)` с `FlowSettings` (τ, SRT/TRT, LES, сила, вход, губка); клетки — `setCells(motions:_:)`; `initialize(field:)`; `throughput`.
- T1.4: вход задаёт скорость, плотность берёт из первой внутренней ячейки; выход держит плотность 1, скорость берёт из последней внутренней (двойной буфер по чётности). Без этого канал терял перепад давления и cD падал на 8 %. Скольжения нет — уходит в S7 вместе с плоскостью симметрии.
- T1.5: TRT без LES при τ → 0,5 разваливается (сфера Re 200), поэтому труба всегда TRT+LES, C_s = 0,17 в нашей нормировке (0,1 расходится). У входа и выхода «губка»: τ плавно до 0,8.
- T1.6: `forces()` мгновенные, усредняет труба; повтор даёт те же биты.
- T1.7: режимы задаются бюджетом ячеек (взгляд 4 млн … эталон 250 млн); скорость в решётке = физический Мах · c_s в пределах 0,02–0,08. Несжимаемые эталоны идут при 0,02–0,03: сопротивление растёт с Махом (max cD Re 100: 3,44 при 0,05 → 3,30 при 0,02). Вокселизация пока на CPU, тела — примитивы (S2 перенесёт на GPU и SDF).
- T1.8: наборы quick, full, perf, accuracy; сфера сверяется с формулой Клифта (точнее на Re 20–260), Шиллер–Науман записан рядом.
- T1.9: срез и линии тока строятся по прореженному снимку (≤ 2 млн точек).

**T1.0 Эталоны.** `Validation/refs/{ghia1982_cavity,schaefer_turek_1996,schiller_naumann,taylor_green}.json`: числа из первоисточников со ссылкой и датой; `Validation/README.md`.
- Тест: `RefsTests/allRefsHaveSourceAndDate`.

**T1.1 Решётка и перевод единиц.** `Sources/CrucibleFlow/Lattice/{D3Q19,LatticeUnits}.swift`
- `enum D3Q19 { static let c: [SIMD3<Int32>]; static let w: [Float]; static let opposite: [Int] }`
- `struct LatticeUnits: Sendable { init(dx: Double, uLattice: Double, uPhys: Double, nuPhys: Double); var dt: Double; var tau: Double; func reynolds(length: Double) -> Double }`
- `LatticeTests`: `weightsSumToOne` · `oppositeIsInvolution` · `equilibriumMoments` (ρ и u точно) · `airCarNeedsLES` (30 м/с, dx 2 см → τ − 0,5 < 1e-5).

**T1.2 Эталонный LBM на CPU (FP64, малые сетки).** `Sources/CrucibleFlow/Reference/ReferenceLBM.swift`
- `struct ReferenceLBM { init(nx: Int, ny: Int, nz: Int, tau: Double, force: SIMD3<Double>); mutating func step(); func density(_ i: SIMD3<Int>) -> Double; func velocity(_ i: SIMD3<Int>) -> SIMD3<Double> }`: SRT и TRT, периодика, отражение, сила по Гуо.
- `ReferenceLBMTests`: `massConservedPeriodic` (дрейф < 1e-12 за 1 000 шагов) · `poiseuilleMatchesAnalytic` (L2 < 1 %).

**T1.3 Ядро на GPU.** `Sources/CrucibleFlow/GPU/{LBMSolver.swift, Shaders/lbm_d3q19.metal}`
- `final class LBMSolver { init(context: GPUContext, grid: GridSize, storage: Storage, collision: Collision, budget: inout GPUBudget) throws; func step(_ n: Int); func snapshot(stride: Int) -> FieldSnapshot }`. Хранение `.fp16s` (по умолчанию) или `.fp32` (для reference и проверок); столкновения `.srt` или `.trt`. `struct GridSize: Hashable, Sendable { nx, ny, nz: Int }`; `struct FieldSnapshot: Sendable { grid: GridSize; stride: Int; rho: [Float]; u: [SIMD3<Float>] }`.
- Esoteric-Pull на месте (Lehmann 2022), раскладка SoA, f − w в FP16. ρ и u не хранятся, а считаются при снимке: 40 Б на ячейку вместо 55, то есть на 37 % больше ячеек в том же бюджете.
- `LBMSolverTests`: `matchesReferenceFP32` (16³, 100 шагов, max|Δρ| < 1e-5) · `matchesReferenceFP16S` (< 2e-3; уточнить по Lehmann et al. 2022, Phys. Rev. E 106, 015308) · `bytesPerCell` (fp16s → 40, fp32 → 78).

**T1.4 Границы.** `Shaders/lbm_boundaries.metal`, `Sources/CrucibleFlow/GPU/CellFlags.swift`: флаги (1 Б) и номер тела (1 Б, `struct BodyID: Hashable, Sendable { let raw: UInt8 }`).
- Типы границ: стенка с отражением; движущаяся стенка (скорость у тела: дорога, колёса); вход со скоростью; выход; скольжение.
- `BoundaryTests`: `couetteLinear` (L2 < 1 %) · `inflowOutflowMassBalance` (< 0,5 %) · `freeSlipNoShear`.

**T1.5 Столкновения и турбулентность.** TRT (Λ = 3/16) и LES Смагоринского; `C_s` — параметр трубы.
- `TurbulenceTests`: `taylorGreenDecay` (Re 100, энергия против аналитики < 2 %) · `highReStaysFinite` (64³, τ → 0,5 с LES, 5 000 шагов без NaN).

**T1.6 Силы.** Обмен импульсом по связям с телом: частичные суммы по threadgroup, затем сумма на CPU в FP64 в фиксированном порядке. Плюс усреднение и детектор установления.
- `func forces(window: Int) -> [BodyID: Force]`; `struct Force: Sendable { var force: SIMD3<Double>; var torque: SIMD3<Double> }`
- `ForceTests`: `deterministicTwice` (одинаковые биты) · `symmetricBodyNoLift` (|Cl| < 1e-3·Cd) · `steadyDetectorFires`.

**T1.7 Расчёт «аэротруба».**
- Файлы: `Sources/CrucibleGeometry/{SDF,Primitives,AABB}.swift` (аналитические формы на CPU); `Sources/CrucibleFlow/Tunnel/{TunnelSizing,Voxelize,TunnelSimulation}.swift`; `Sources/CrucibleCore/Run/{Simulation,RunService,RunResult,Fidelity}.swift`.
- `protocol Simulation: Sendable { static var kind: String { get }; func run(_ g: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @Sendable (Double) -> Void) async throws -> RunResult }`
- `struct RunResult: Codable, Sendable { kind: String; fidelity: Fidelity; metrics: [String: Measured]; series: [String: [SIMD2<Double>]]; fields: [String] }`; `struct Measured { value: Double; unit: UnitSymbol; uncertainty: Double? }`
- `TunnelSizing.grid(for body: AABB, fidelity: Fidelity, budget: GPUBudget) throws -> (GridSize, LatticeUnits)`. Перед телом ≥ 0,7 L, за ним ≥ 1,4 L, загромождение ≤ 5 %.
- `RunService` кэширует результат по хешу графа, режиму и версии решателя.
- `TunnelTests`: `referenceBodySizing` (кузов 4,5 × 1,8 × 1,5 м, dx 2 см → 77 млн ячеек ± 10 %) · `overBudgetThrows` · `cacheHitSameHash`.

**T1.8 Проверки и скорость.** `Sources/crucible/Validate.swift`, `Validation/cases/*.json`
- `crucible validate --suite quick|full|perf` печатает таблицу «случай · наше · эталон · допуск · ок»; при провале код выхода не 0.
- quick (< 60 с, входит в `scripts/check`): Пуазейль, Куэтт, каверна Re 100 (Ghia), цилиндр 2D-1 (Шефер–Турек, Re 20). full: каверна Re 1000, цилиндр 2D-2 (Re 100, St), 3D-1Z, сфера Re 50 и 200 (Шиллер–Науман ± 8 %), Тейлор–Грин. perf: MLUPs/с на 128³ и 256³.

**T1.9 Поток в приложении.** `Sources/CrucibleUI/Viewport/{FlowSliceLayer,StreamlineLayer,Colormap}.swift` и верстак «Аэротруба».
- Срез |u| или давления; линии тока с трассировкой на GPU.
- Живой прогон в режиме look, HUD: MLUPs/с, шаг, Cd. Форма и скорость меняются в инспекторе.
- Тесты: `ColormapTests/monotoneLightness` · `StreamlineTests/uniformFlowStraightLines`.

## S2. Формы и живая труба (≈10)

- SDF-граф: примитивы, сглаженные булевы операции, сдвиг, поворот, зеркало, оболочка. Кодоген в MSL; параметры идут буфером, поэтому перекомпиляция только при смене структуры. Рендер лучами с тенями и AO.
- Импорт STL/OBJ/USDZ через ModelIO, вокселизация лучом с проверкой замкнутости.
- Интерполированное отражение (Bouzidi): расстояния до стенки берутся из SDF.
- Генераторы:
  - крыло NACA 4/5: хорда, размах, крутка, стреловидность, сужение;
  - тело Ахмеда с углом скоса;
  - кузов (~20 параметров): хэтч, фастбэк, седан;
  - вращающиеся колёса и дорога-лента.
- Живая труба: режим look идёт постоянно, правка формы перевокселизирует ≤ 50 мс на 10 млн ячеек, Cd обновляется.
- История прогонов и сравнение A/B. Пресеты форм с источниками.
- Ворота:
  - тело Ахмеда 25° и 35° против Ahmed 1984 по всем режимам: погрешность записывается, цель ±15 % на fine;
  - NACA 0012, Cl(α 0–8°) против Ladson 1988: ±10 %;
  - скриншоты на уровне «дорого».

## S3. Чат-помощник v1 (≈8)

- `protocol LLMProvider: Sendable { func respond(_ c: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, Error> }`.
- Провайдеры:
  - Apple Foundation Models: бесплатно, на устройстве;
  - Claude API: ключ в Связке ключей;
  - сценарный: для тестов.

  Переключатель в настройках (решение 04.11). MLX — позже, если влезет в 3 ГБ.
- Инструменты строятся из схемы: `find_parameters`, `get_component`, `set_parameter` (значение текстом с единицами), `add_component`, `replace_component`, `load_preset`, `run`, `get_run`, `compare_runs`, `explain`, `undo`.
- Правки идут только через `ProjectStore.apply(origin: .assistant)`. В чате правка видна чипом «параметр: было → стало [Отменить]».
- Промпт: числа только из прогонов или с пометкой «оценка»; язык собеседника; химический запрет.
- Пробник: работает ли Foundation Models из .app и какой у неё контекст.
- По желанию — MCP-мост на официальном Swift SDK: те же инструменты для Claude Desktop или Code по подписке, без API-ключа.
- Ворота:
  - 60 команд (30 ru, 15 uk, 15 en): 30 для настройки, 30 скрытых;
  - на скрытых ≥ 90 % верных правок у Claude, сверка по графу;
  - у Apple FM результат записывается;
  - прогон Claude — только после «да», он платный.

## S4. Двигатель: цикл и стенд (≈9)

- Кинематика: диаметр, ход, шатун, степень сжатия, смещение.
- Однозонный цикл по углу: горение по Вибе, теплоотдача Вошни, трение Чена–Флинна, наполнение по уравнению отверстия. Термодинамика по NASA-7 (открытые данные GRI-Mech), без сайдкара.
- Компоновка: рядный, V, оппозит, W; угол развала, порядок работы, уравновешенность (силы и моменты 1-го и 2-го порядка).
- Стенд: момент, мощность, BSFC, p-V. Предупреждения о пределах: скорость поршня, пиковое давление.
- Пресеты: 6 моторов «класса» известных с источниками паспортных цифр.
- Ворота:
  - Отто, η = 1 − r^(1−γ): ±0,5 %;
  - прокрутка без горения, pV^n: ±1 %;
  - паспортные пики: ±10 % на калибровке, ±15 % на отложенных;
  - стенд на 25 точек — меньше 1 с.

## S5. Газообмен, наддув, детонация (≈9)

- Клапаны из кулачка: длительность, подъём, фазы, VVT.
- 1D-трубы конечными объёмами (Эйлер, трение, теплообмен); стыки, ресивер, дроссель, коллектор, глушитель.
- Турбо: обобщённые карты компрессора и турбины с масштабом, интеркулер, перепускной клапан, нагнетатель.
- Детонация: Ливенгуд–Ву с корреляцией Дуо–Эйзата по октановому числу; автоугол (MBT или предел детонации).
- Ворота:
  - Сод против точного решения: L1 < 2 %;
  - Гельмгольц: ±3 %;
  - длина впуска сдвигает пик момента в нужную сторону (пример из Heywood);
  - турбо-пресет попадает в паспорт ±15 %.

## S6. Машина (≈7)

- Масса, центр масс, инерции; шины Pacejka MF с открытыми наборами коэффициентов.
- Трансмиссия: передачи, главная пара, КПД, старт.
- Аэродинамика: Cd·A и прижим по осям — из трубы или вручную.
- Испытания: 0–100, 402 м, максималка, 100–0, кольцо, круг квазистатикой (подход OpenLAP), g-g.
- Ворота: 3–5 известных машин против опубликованных замеров ±10 %.

## S7. Точность аэро (≈8)

- Стеночная модель для LBM; кумулянты D3Q27 по желанию.
- Блочное уточнение сетки 2:1; плоскость симметрии и скольжение.
- Неотражающий выход вместо губки; устойчивость TRT при τ → 0,5 без LES; набор `accuracy` (сфера Re 200 на D = 32) должен стать зелёным.
- Выборка геометрий DrivAerML — после «да» на скачивание.
- Ворота:
  - тело Ахмеда ±8 % на fine;
  - DrivAerML: средняя ошибка Cd ≤ 8 %, ранги вариантов ρ ≥ 0,8;
  - reference ≤ 30 мин.

## S8. Жидкости и тепло (≈9)

- Жидкости: вода, масла, глицерин, мёд (с источниками свойств); неньютоновские — степенной закон, Карро.
- Тепло: D3Q7 и Буссинеск, сопряжённая теплопроводность в твёрдом. Отсюда радиатор с вентилятором для «процессоров».
- Свободная поверхность (VOF-PLIC): налить, плеснуть, бак, лодка на волне; частицы-маркеры.
- Ворота:
  - плотина против Martin & Moyce 1952: ±5 %;
  - конвекция в полости против de Vahl Davis 1983: Nu ±3 %;
  - степенная жидкость: ±2 %.

## S9. Химлаборатория (≈7)

- Сайдкар: Python venv (cantera, coolprop, rdkit; xtb позже через micromamba), ставится после «да». JSON-RPC по stdio, рукопожатие версий, таймауты; клиент — actor `SidecarClient`.
- Панели: равновесие и температура пламени, задержка воспламенения, скорость пламени, свойства веществ, молекулы (SMILES → 3D, просмотр, энергия по xtb).
- Инструменты чата для химии; химический запрет и в промпте, и в инструментах.
- Ворота:
  - CH₄/воздух, φ = 1: ±1 % от GRI-Mech 3.0;
  - скорость пламени — в опубликованном интервале;
  - вода совпадает с IAPWS через CoolProp.

## S10. Прочность и материалы (≈9)

Запрос владельца 04.11: испытывать материалы и корпуса (машина, ракета, дрон) в статике и в движении — нагрузка, давление, температура, разрушение.
- Материалы с источниками: сталь, алюминиевые и титановые сплавы, углепластик, пластики; свойства зависят от температуры (модуль, предел текучести), пороги плавления и разложения.
- Воксельный МКЭ на SDF-сетке (шестигранники, линейная упругость); бесматричный PCG на Metal: сначала Якоби, потом многосеточный. Теплопроводность на той же сетке; температурные напряжения.
- Нагрузки: опоры и силы выбором граней; давление и трение с поверхности из потока (S1/S2/S7, позже нагрев из S15); инерция при разгоне и вибрации.
- События на шкале времени: «давить», «дуть», «нагреть до», «удар» — с нарастанием и длительностью; результат по кадрам.
- Разрушение: текучесть по Мизесу, потеря устойчивости, плавление и разложение по температуре; места разрушения подсвечены, деталь отмечена «не выдержала».
- Ворота:
  - консоль против Эйлера–Бернулли: < 3 %;
  - Кирш, Kt ≈ 3: ±10 %;
  - стержень с нагревом против аналитики температуры и удлинения: ±2 %;
  - 10 млн вокселов < 30 с.

## S11. Процессоры и чипы (≈10)

Владелец 04.11: «процессоры» — это настоящие процессоры и чипы, вплоть до своих ИИ-ускорителей.
- Логика: событийный симулятор (вентили, триггеры, регистры, АЛУ, память, такт).
- Свой процессор: учебный 8-битный, затем RISC-V RV32I с конвейером и кэшами; ассемблер, прогон программ.
- ИИ-ускоритель: систолическая матрица умножения, своя маленькая нейросеть на нём; производительность и энергия по модели roofline.
- Путь к кристаллу: синтез и размещение открытыми инструментами (Yosys, OpenROAD) на открытом техпроцессе (SkyWater 130 нм) через сайдкар; площадь, частота, мощность. Скачивание PDK — при старте среза.
- Аналоговая часть: свой MNA (R, C, L, диод, MOSFET) для питания и проверки ячеек.
- Нагрев: мощность блоков → тепловая RC-сеть → температура; радиатор из S8.
- Ворота: проходят официальные riscv-tests; ускоритель считает верно и попадает в свою roofline ±10 %; RC/RLC < 0,5 %; синтез учебного ядра проходит.

## S12. Звук и езда (≈9)

- Звук: давление на срезе выхлопа из S5 в реальном времени → `AVAudioSourceNode`, плюс впуск и механика. Если полная модель не успевает — облегчённая.
- Езда:
  - 14 степеней свободы: кузов 6, вращение колёс 4, ход подвески 4;
  - GameController или клавиатура;
  - процедурные трассы;
  - телеметрия, повторы.
- Ворота:
  - пик спектра на частоте вспышек (об/мин / 60 × цилиндры / 2): ±2 %;
  - без провалов при буфере < 10 мс;
  - 120 к/с.

## S13. Перебор, оптимизация, быстрые модели (≈8)

- Очередь прогонов (сохраняется); перебор по сетке и LHS.
- CMA-ES; байесовская оптимизация для дорогих LBM.
- Чувствительность → совет чата «что поменять ради цели».
- Быстрые модели: MLP на наших прогонах (MLX Swift или Metal) с неопределённостью; NeuralFoil для профилей через сайдкар.
- Топологическая оптимизация (SIMP) на воксельном МКЭ.
- Ворота:
  - известные минимумы тестовых функций найдены;
  - ошибка быстрой модели на отложенных прогонах записана;
  - совет чата улучшает цель в ≥ 80 % случаев.

## S14. Ракеты (≈10)

- Атмосфера (стандартная, до 86 км, выше экспонента), гравитация по высоте, профиль ветра.
- Твёрдое топливо: заряд как SDF (звезда, канал, конус), горение по закону Сен-Робера r = a·Pⁿ, расход через критическое сечение, кривая тяги. Жидкое: давление в камере, O/F, сопло, Isp и коэффициент тяги из равновесной термохимии (NASA-9, как в S4). Тяга зависит от давления снаружи.
- Планер: Barrowman (центр давления, устойчивость); Cd(M) и CNα из формул, позже из S15.
- Динамика: 6 степеней свободы с переменной массой, ступени и разделение, парашют, ветер.
- Навигация: GNSS и инерциальная система с шумами датчиков, фильтр Калмана, программа выведения по тангажу.
- Орбита: элементы Кеплера, Δv-бюджет, выход на низкую орбиту, возвращение (нагрев по Саттону–Грейвсу).
- Пресеты: хобби-ракета (моторы из каталога ThrustCurve.org, скачать при старте среза), зондирующая, малый носитель, классы «Фалкон 9» и «Сатурн V» по публичным данным.
- Ворота: Циолковский ±0,5 %; суммарный импульс моторов ThrustCurve ±3 %; записанные полёты по апогею и скорости ±10 %; центр давления против OpenRocket.

## S15. Сжимаемый поток и сверхзвук (≈9)

- Уравнения Эйлера и Навье–Стокса на декартовой сетке: конечные объёмы, HLLC, MUSCL, RK3, погружённая граница на SDF, FP32 на Metal.
- Сопла (квази-1D и осесимметричное), обтекание ракеты и тел на M 0,3–5, ударные волны, трансзвук. Таблицы Cd(M), CNα, центра давления идут в S14.
- Ворота: косой скачок θ-β-M ±1 %; сфера Cd(M) против Henderson ±8 %; задачи Сода и 2D Римана (L1); сопло Лаваля по площади ±1 %.

## S16. Дроны (≈10)

- Коптеры и самолётного типа: рама, винты (теория элемента лопасти и импульса), бесколлекторные моторы и регуляторы, батареи (модель разряда), массы и инерции.
- Аэродинамика корпуса и крыла — из трубы (S2/S7) или по формулам.
- Автопилот: каскад ПИД (угловые скорости → углы → скорость → позиция), микширование моторов. Навигация: GNSS/INS, барометр, магнитометр с шумами, фильтр Калмана; миссии по точкам, возврат домой.
- Пресеты: квадрокоптер 5", квадрокоптер для съёмки, дрон самолётного типа.
- Ворота: тяга и мощность винтов против UIUC Propeller Data (±10 %); висение и время полёта против паспорта пресета (±15 %); удержание точки на ветру.

## Риски

| # | Риск | Признак | Что делаем |
|---|---|---|---|
| R1 | LBM на кузове врёт: без стеночной модели силы до 2× | Ahmed в S2 вне ±15 % | честная погрешность в интерфейсе; S7 поднять выше S4 |
| R2 | ядро медленнее оценки | perf < 2 500 MLUPs/с | Metal System Trace, раскладка, размер threadgroup; в крайнем случае ужать режимы |
| R3 | объём: 14 срезов | срез вдвое больше оценки | каждый срез играбелен сам по себе, порядок двигает владелец |
| R4 | чат путает параметры или выдумывает числа | < 90 % на скрытом наборе | только инструменты схемы, сверка графа, отложенный набор |
| R5 | сборка Cantera и прочих | пробник S9 падает | micromamba; в крайнем случае таблицы заранее |
| R6 | память: LBM + LLM + интерфейс | `memory_pressure` не normal | бюджет GPU, LLM ≤ 3 ГБ, снимки поля с шагом |
| R7 | Foundation Models мала или недоступна из .app | пробник S3 | Claude API или MCP-мост |
| R8 | звук не успевает | ядро CPU занято > 50 % | облегчённая модель выхлопа |
| R9 | FP16 портит точность | расхождение с FP32 больше допуска | reference в FP32 (вдвое больше памяти) |
| R10 | сверхзвуковой решатель (S15) — самая трудная новая часть | ударные волны размазаны или звенят | ограничители потока, отдельные тесты Римана; пока работаем на формулах S14 |

## Решения владельца

- **D1. Порядок срезов.** По умолчанию S0 → S15. Можно поднять двигатель (S4–S5) выше чата, точность аэро (S7) выше двигателя или ракеты (S14) сразу после S6.
- **D2. Провайдер чата.** Переключаемый (решено 04.11); какой по умолчанию — после пробника в S3.
- **D3. Сайдкар** (PyPI, сотни МБ) — в S9.
- **D4. DrivAerML** (единицы ГБ) — в S7.
- **D5. Имя и язык.** Имя «Crucible»; интерфейс сейчас ru, uk и en потом.
- **D6. Объём техники** (как понял 04.11): наземная техника и ракеты, без самолётов и судов; военное только по механике, без поражающих факторов. Поправь, если иначе.

## Как идём

- **Старт среза.** Сверить эталоны из первоисточников (`Validation/refs`, ссылка и дата) и расписать задачи среза здесь, не больше 20 строк на задачу.
- **Работа.** Задача за задачей: падающий тест → код → `scripts/check` → коммит (английский, повелительный) → строка отчёта. Пуш — только по просьбе.
- **Когда останавливаюсь.** Только если меняется контракт между срезами, тест дважды не зеленеет или владелец просил точку.
- **Конец среза.** Ворота (`crucible validate`), скриншоты, отчёт в одну-две строки, детали в этом файле.
