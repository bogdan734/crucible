<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Значок Crucible">
</p>

<h1 align="center">Crucible</h1>

<p align="center">
  <b>Инженерная песочница для Mac.</b><br>
  Начерти деталь, нагрузи, нагрей, обдуй, прокатись на ней, сожги что-нибудь —<br>
  а что изменить, скажи помощнику обычными словами.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26-000000?logo=apple&logoColor=white" alt="macOS 26">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2">
  <img src="https://img.shields.io/badge/GPU-Metal-5E5CE6" alt="Metal">
  <img src="https://img.shields.io/badge/CAD-FreeCAD%201.1-418FDE" alt="FreeCAD 1.1">
  <img src="https://img.shields.io/badge/CFD-LBM%20%2B%20OpenFOAM-2EA44F" alt="LBM и OpenFOAM">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="Лицензия MIT"></a>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="#быстрый-старт">Быстрый старт</a> ·
  <a href="#сверено-с-эталонами">Сверено с эталонами</a> ·
  <a href="#помощник">Помощник</a>
</p>

![Окно Crucible: дерево модели, 3D-вид с кубом видов и стандартными видами, шаги CAD-детали](docs/images/window.png)

## Как в CAD

Если вы работали в Fusion 360, Inventor или SolidWorks, вид слушается так, как привыкли руки.

| Что сделать | Мышь или трекпад | Клавиши |
|---|---|---|
| Вращать | левая кнопка, два пальца по трекпаду | |
| Сдвинуть | средняя или правая кнопка, ⇧ + два пальца | |
| Масштаб | колесо, щипок | |
| Показать всё | двойной щелчок средней кнопкой | ⌘0 |
| Спереди, сзади, слева, справа, сверху, снизу, изометрия | кубики над видом или куб видов | ⌘1 … ⌘7 |
| Передвинуть деталь | потянуть за стрелки | |
| Найти любой параметр | | ⌘K |
| Спросить помощника | | ⌘J |

Средняя кнопка — по вашей привычке: меню **Виды → Средняя кнопка мыши**: *Fusion 360 / Inventor / AutoCAD* (сдвиг, с ⇧ — вращение) или *SolidWorks* (вращение, с ⌃ — сдвиг).

Ещё: куб видов с гранями, рёбрами и углами; дерево модели, которое раскрывается до выбранного; строка состояния с выделением, подсказками мыши и единицами; параметры формулами (`body.length / 2 + 5 mm`); линейка, разрез, разнесённый вид; отмена всего, включая правки помощника.

## Что внутри

<table>
<tr>
<td width="50%" valign="top">
<h3>CAD и чертежи</h3>
<p>Параметрические операции на FreeCAD: эскизы, выдавливания, вырезы, вращения, по сечениям и по траектории, отверстия, скругления, оболочки, массивы; стандартные детали от болтов до шестерён и подшипников. STEP и STL, развёртка листа, проверка для 3D-печати, чертежи с размерами.</p>
<p><img src="docs/images/drawing.png" alt="Чертёж уголка: три вида и изометрия, размеры, основная надпись"></p>
</td>
<td width="50%" valign="top">
<h3>Прочность и тепло</h3>
<p>Напряжения и прогибы считает CalculiX и рисует на детали — от нуля до предела текучести; большие прогибы, контакт и удар; стационарная теплопроводность с источниками тепла.</p>
<p><img src="docs/images/stress.png" alt="Напряжения по Мизесу на нагруженной пластине с двумя отверстиями"></p>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<h3>Мир вокруг проекта</h3>
<p>Настоящий рельеф Copernicus DEM, Солнце по дате и часу, погода, дороги из OpenStreetMap и глобус с орбиты.</p>
<p><img src="docs/images/world.png" alt="Альпы Шабле утром по данным высот"></p>
</td>
<td width="50%" valign="top">
<h3>Помощник правит модель</h3>
<p>Слова становятся вызовами инструментов; каждую правку видно и можно отменить. Разговор настоящий: <code>qwen2.5:3b</code> на самом Mac через Ollama.</p>
<p><img src="docs/images/chat.png" width="360" alt="Чат: высота бруска 300 мм, затем скорость потока 120 км/ч"></p>
</td>
</tr>
</table>

| Область | Что можно |
|---|---|
| **Потоки** | Живая аэротруба на видеокарте (решётка Больцмана, Metal), пока меняете форму; OpenFOAM для чисел, которым можно верить: обтекание, трубы, свободная поверхность, степенные жидкости, струи, теплообмен жидкости и твёрдого тела, скачки и сопла |
| **Машины** | Езда на машине с 14 степенями свободы (клавиатура или геймпад) с телеметрией; круг Нюрбургринга; торможение, скидпад и уклон в Project Chrono |
| **Двигатели** | Расчёт цикла по углу поворота вала, кривые момента и звук двигателя |
| **Ракеты и дроны** | Моторы и траектории с ветром, волновое сопротивление на сверхзвуке; время полёта и миссии коптеров и крыла |
| **Химия** | Равновесие, задержка воспламенения, скорость пламени (GRI-Mech 3.0); оценки веществ и композитов |
| **Электроника** | От вентилей до 8-битного процессора и конвейерного RV32I с кэшами; систолическая матрица; аналоговые схемы (MNA); нагрев чипа |

## Сверено с эталонами

Числа из собственных проверок проекта; подробности и даты — в [PLAN.md](PLAN.md), эталонные данные с источниками — в [Validation/refs](Validation/refs).

| Проверка | Расхождение | Эталон |
|---|---|---|
| NACA 0012, сопротивление при 0° (OpenFOAM) | −0,9 % | Ladson, 1988 |
| NACA 0012, подъёмная сила при 10° и 15° (OpenFOAM) | +1,6 %, +0,5 % (сопротивление при 15°: +19 %) | Ladson, 1988 |
| Тело Ахмеда, сопротивление при скосе 25° и 35° (OpenFOAM) | +6,9 %, **+13,3 %** (35° не проходит ворота 10 %) | Ahmed, 1984 |
| Задержка воспламенения CH₄/воздух, 1200–1600 K, 1 и 10 атм | до 0,01 % | Cantera |
| Скорость ламинарного пламени CH₄/воздух | до 0,4 % | Cantera |
| Шар вдавлен в плиту: сила при заданном сближении, радиус пятна | +2,5 %, +4,0 % | теория Герца |
| Конвейерное ядро RV32I | 42 из 42 тестов `rv32ui` | riscv-tests |
| Круг Нордшляйфе на BMW 335i | +4,7 % | sport auto, 2006 |
| Время полёта 3DR IRIS+ | +7,6 % | руководство |

**Живую трубу читайте как набросок, а не замер.** На отрывных течениях её уровни на решётке Больцмана дают сопротивление в 2–3 раза выше эталонов. Для чисел — OpenFOAM.

## Быстрый старт

Нужны Mac с macOS 26 и Xcode 26 (Swift 6.2). Разрабатывается и замеряется на M3 Max.

```bash
git clone https://github.com/bogdan734/crucible.git && cd crucible
```

```bash
scripts/bundle && open .build/Crucible.app
```

Приложение открывается системным окном «Открыть»; выберите **Новый документ**. Или из терминала:

```bash
swift run crucible new demo.crucible && open -a .build/Crucible.app demo.crucible
```

Части возможностей нужны другие программы. Каждая необязательна: без неё работает всё остальное.

| Программа | Что открывает | Где Crucible ищет |
|---|---|---|
| [FreeCAD](https://www.freecad.org/downloads.php) 1.1 | CAD-детали, чертежи, STEP, прочность и тепло | `vendor/FreeCAD.app`, затем `/Applications/FreeCAD.app` |
| [OpenFOAM v2606 для macOS](https://github.com/gerlero/openfoam-app) | эталонный расчёт потоков | `vendor/openfoam/`, затем `/Applications` |
| Project Chrono 10 и Eigen | многотельные испытания машин | собрать: `scripts/build-chrono && scripts/build-vehicle` |
| Тайлы Copernicus DEM GLO-30 | рельеф в режиме «Мир» | папка из Настройки → Мир |
| [Ollama](https://ollama.com/download) | бесплатный помощник на вашем Mac | `localhost:11434` |

`CRUCIBLE_VENDOR` указывает другую папку `vendor`.

## Помощник

Чат в правой панели (⌘J) работает с любым из этих. Платного ничего нет, пока вы сами не выберете платного.

| Кто отвечает | Цена | Что нужно |
|---|---|---|
| `ollama` | бесплатно, на вашем Mac | [Ollama](https://ollama.com/download) и модель с инструментами, например `ollama pull qwen2.5:3b` |
| `openrouter`, `gemini`, `groq`, `mistral`, `cerebras`, `github`, `nvidia`, `sambanova`, `huggingface` | бесплатные тарифы с лимитами сервиса | ваш ключ этого сервиса |
| `custom` | ваш | любой API, совместимый с OpenAI (LM Studio, vLLM, шлюз компании) |
| `claude`, `hybrid` | платно (Anthropic) | `ANTHROPIC_API_KEY` |

У каждого свои настройки в файле `.env`, который git не видит:

```bash
cp .env.example .env
```

Или **Настройки → Помощник → «Открыть файл .env»**. Выбор в настройках главнее `CRUCIBLE_PROVIDER`; если не выбрано ничего, чат берёт Claude при заданном `ANTHROPIC_API_KEY`, иначе первый бесплатный сервис, чей ключ есть.

```bash
swift run crucible services
```

```bash
swift run crucible models openrouter
```

Маленькие локальные модели справляются слабо: в проверке проекта из 64 команд модели на 2–4 ГБ выполнили верно 12–45 %. Для настоящей работы — большая модель у провайдера. Как мерили и чего не мерили: [docs/free-models.md](docs/free-models.md).

Чат отправляет выбранному сервису ваши сообщения и дерево проекта. Ключи читаются только из `.env` или Связки ключей и не пишутся ни в проекты, ни в логи.

## Как устроено

```mermaid
flowchart LR
  App[CrucibleApp<br>SwiftUI] --> UI[CrucibleUI<br>окна, 3D-вид на Metal]
  CLI[crucible<br>командная строка] --> Assistant
  UI --> Assistant[CrucibleAssistant<br>чат и инструменты]
  Assistant --> Physics[Flow · CAD · Engine · Rocket<br>Vehicle · Chem · Circuit · World]
  UI --> Geometry[CrucibleGeometry<br>поля расстояний, сетки]
  Physics --> Core[CrucibleCore<br>единицы, граф модели, команды]
  Geometry --> Core
```

Модель хранит только СИ. Любая правка, мышью или помощником, — одна команда, поэтому отмена и история покрывают всё.

```bash
scripts/check
```

собирает, гоняет тесты и проверки из командной строки — около десяти минут. Одна задача — один коммит, у каждого поведения свой тест.

## Лицензия

Код — под [лицензией MIT](LICENSE). Данные живут по условиям своих источников: выгрузки дорог в `Validation/refs` — данные OpenStreetMap (ODbL), у эталонов и механизмов источник назван в самих файлах ([сторонние лицензии](THIRD_PARTY_NOTICES.md)). Программы, которые Crucible запускает (FreeCAD, CalculiX, OpenFOAM, Chrono), распространяются по своим лицензиям и в репозиторий не входят.

## Данные и благодарности

Crucible стоит на [FreeCAD](https://www.freecad.org) и [CalculiX](https://www.calculix.de), [OpenFOAM](https://www.openfoam.com), [Project Chrono](https://projectchrono.org), [Eigen](https://eigen.tuxfamily.org), [GRI-Mech 3.0](http://combustion.berkeley.edu/gri-mech/), [Cantera](https://cantera.org) (эталон), [riscv-tests](https://github.com/riscv-software-src/riscv-tests), [Yosys](https://yosyshq.net/yosys/) и [OpenROAD](https://theopenroadproject.org).

Дороги © участники [OpenStreetMap](https://www.openstreetmap.org/copyright) (ODbL). Картинки рельефа содержат данные Copernicus DEM: © DLR e.V. 2010–2014 and © Airbus Defence and Space GmbH 2014–2018, provided under COPERNICUS by the European Union and ESA; all rights reserved.

<sub>Картинки нарисованы вне экрана собственными видами и рендерерами приложения: <a href="Tests/CrucibleUITests/ReadmeShotsTests.swift">ReadmeShotsTests</a>.</sub>
