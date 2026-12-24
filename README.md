<p align="center">
  <img src="ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-256.png" width="150" alt="Orange fox, the logo of the mod">
</p>

<h1 align="center">Soturine's Chaos Randomizer</h1>

<p align="center">
  A BeamNG.drive mod that randomizes your vehicle, keeps the best ones in a garage<br>
  and fills the map with AI opponents.
</p>

<p align="center">
  <a href="https://github.com/Soturine/beamng-soturine-chaos-randomizer/releases"><b>Download</b></a> ·
  <a href="https://soturine.github.io/beamng-soturine-chaos-randomizer/">Website</a> ·
  <a href="docs/USER_GUIDE.md">User guide</a> ·
  <a href="docs/TROUBLESHOOTING.md">Problems?</a> ·
  <a href="#how-it-is-built">How it is built</a> ·
  <a href="#em-português">Em português</a>
</p>

<p align="center">
  <img src="docs/images/scrambled-car.jpg" height="250" alt="A coupe with a truck bumper, a wing, two radio antennas and wheels without tires">
  <img src="docs/images/formation-preview.jpg" height="250" alt="A pickup without its bed and three opponents, with the planned places drawn on the ground">
</p>
<p align="center"><sub>In the game, with v0.8.0: a car after Full Random, and the preview of a formation.</sub></p>

## What it is for

BeamNG.drive has thousands of parts and more than 1,800 ready-made vehicles, and most players never see most of them. This mod turns them into surprises: press one button and drive whatever comes out, keep the good ones, and give yourself somebody to race, chase or run away from.

<img src="docs/images/interface-tour.gif" align="right" width="330" alt="A tour of the app: full random with its progress, the garage, and an event from choosing cars to running it">

### Chaos

- **Random car** swaps your vehicle for another one you have installed.
- **Scramble** keeps your vehicle and mixes its parts, tuning and paint.
- **Full random** does both.
- The **chaos level** goes from small changes to complete madness.
- Lock the parts that must stay, and undo the last change.

### Garage

- Save a vehicle and get the same parts, tuning and paint back later.
- Compare two vehicles, or export one to share it.

### Events

- Create opponents and choose a formation from small drawings.
- See their places on the ground, then line them up with one click.
- Let them follow you, chase, flee, drive in convoy, roam, cause traffic or swarm around you.
- Send them to a destination, along a route, or along a path you drove yourself.

The app has a compact mode, adapts to the size you drag it to, and works with the vehicles of the game and of other mods. In split-screen, it never touches a vehicle that another player is in.

<br clear="right">
<sub>The tour shows the real interface of v0.9.0 with example data, drawn outside the game.</sub>

## Install

1. Open the [releases page](https://github.com/Soturine/beamng-soturine-chaos-randomizer/releases) and download `soturine_chaos_randomizer_<version>.zip` from the newest release. Do not use the "Source code" files.
2. Put the ZIP in the `mods` folder of BeamNG **without extracting it**. On Windows it is usually `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\mods`.
3. Remove any older ZIP of this mod. Your settings and saved vehicles stay.
4. Start BeamNG, enter a map, open **UI Apps** and add **Soturine's Chaos Randomizer**.

[Installation](docs/INSTALLATION.md) also explains how to check the downloaded file.

## First steps

1. In **Chaos**, press **Full random**. Too wild? Lower the slider and try again.
2. Found a good one? Open **Garage** and save it.
3. In **Events**, generate a few opponents, choose a formation, press **Place all**, choose a behavior and start.

If something takes too long, use **Cancel** in the app instead of deleting the vehicle.

## Good to know

- The mod is **experimental**. A random vehicle can come out impossible to drive; that is part of the fun, and Undo is there for it.
- It is made for BeamNG.drive **0.41**. The minimum is 0.39.
- The interface follows the language of the game: English, Português (Brasil), Español, Deutsch, Français, Polski, Русский, Українська, Čeština, Svenska, Türkçe and 中文（简体）. Nine of them still need a review by native speakers; corrections are welcome.
- There is no online multiplayer support, and BeamNG does not support mods on PS5.
- Vehicles from other mods can miss parts or behave in unexpected ways.
- The mod saves only its own settings, saved vehicles and pictures, in its own folder. It uses no internet connection.

What was tested, and what still waits for a test in the real game, is in [current validation](docs/status/CURRENT_VALIDATION.md).

## Em português

O mod sorteia o seu veículo, guarda os melhores em uma garagem e enche o mapa de adversários controlados pela IA.

1. Abra a [página de versões](https://github.com/Soturine/beamng-soturine-chaos-randomizer/releases) e baixe o arquivo `soturine_chaos_randomizer_<versão>.zip` da mais nova. Não use os arquivos "Source code".
2. Coloque o ZIP na pasta `mods` do BeamNG **sem extrair**. No Windows, ela costuma ficar em `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\mods`.
3. Remova o ZIP antigo do mod, se houver. Suas configurações e seus carros salvos continuam lá.
4. Abra o jogo, entre em um mapa, abra os **Apps de interface** e adicione o **Soturine's Chaos Randomizer**.

Para começar, aperte **Aleatório total**. Gostou do carro? Salve na **Garagem**. Quer companhia? Gere adversários em **Eventos**.

## How it is built

This part is for developers, and for anyone who wants to see how the project works.

The mod is about 29,000 lines of Lua inside the game engine and a Vue 3 interface that runs in the browser built into BeamNG. The two sides only talk through a versioned list of allowed commands.

```mermaid
flowchart LR
  UI["Vue 3 app<br>12 languages"] -- "allowed commands" --> R["Command router"]
  R --> C["Coordinators<br>chaos, garage, race, AI"]
  C --> O["Operations<br>time limit, cancel, rollback"]
  O --> H["Host layer<br>every call to the game"]
  H --> G["BeamNG.drive"]
  G -- "what really happened" --> O
  C -- "changed state only" --> UI
```

Some of the problems it solves:

- **The game answers late, or with something else.** Replacing a vehicle takes many frames and can fail halfway. Every step reads the result back from the vehicle, has a time limit, and can be rolled back to the car you had.
- **Never delete the wrong car.** A vehicle is removed only if the current operation can prove that it created it. Late answers from an older operation are ignored.
- **Parts appear while you change parts.** A new engine brings new slots. The mod scans the tree again until nothing new appears, within a fixed number of passes.
- **The same seed gives the same car**, as long as the game, the installed content and the settings are the same.
- **A frame lasts 16 ms.** Long work, such as reading 1,800 configurations, is split over many frames.

How it is checked:

- One command runs more than 500 Lua test cases, the interface tests and the package checks, and builds a ZIP that is identical byte by byte on every computer.
- `tools/live_run.py` starts the real game without a window, with its own user folder, and drives the packaged mod through more than 20 scenarios. It has found defects that no simulated test showed.
- Every release keeps its [test record](docs/testing/) and the [cause of each defect](docs/testing/v0.8.1/ROOT_CAUSE_REPORT.md), and says what has *not* been tried.

```text
npm ci --ignore-scripts
npm run verify
python tools/live_run.py --help
```

Start with [Architecture](docs/ARCHITECTURE.md) and the rules in [`AGENTS.md`](AGENTS.md). More: [UI protocol](docs/UI_PROTOCOL.md), [safety model](docs/SAFETY_MODEL.md), [Vehicle DNA](docs/VEHICLE_DNA.md), [AI behaviors](docs/PLAYGROUND.md), [translations](docs/I18N.md), [security](SECURITY.md) and [changelog](CHANGELOG.md).

## License

[Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for the required attribution. This is a fan project, not made or endorsed by BeamNG GmbH.
