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
  <a href="docs/USER_GUIDE.md">User guide</a> ·
  <a href="docs/TROUBLESHOOTING.md">Problems?</a> ·
  <a href="#em-português">Em português</a>
</p>

![The app in four views: Chaos, Garage, Events formation and Events behavior](docs/images/interface.png)

<sub>The interface of v0.9.0 with example data, drawn outside the game.</sub>

## What it does

**Chaos**

- **Random Car** swaps your vehicle for another one you have installed.
- **Scramble** keeps your vehicle and mixes its parts, tuning and paint.
- **Full Random** does both: a new vehicle, then everything mixed.
- The **Chaos** slider goes from small changes to complete madness. Locks keep the parts you choose, and Undo brings back the previous vehicle.

**Garage**

- Save a vehicle you like and bring back the same parts, tuning and paint later.
- Compare two vehicles, or export one to share it.

**Events**

- Create opponents, preview the formation on the ground and line them all up with one click.
- Tell them to follow you, drive in convoy, chase, flee, roam, cause traffic or swarm around you.
- Send them to a destination, along a route, or along a path that you drove yourself.

It works with the vehicles of the game and with installed mods. In split-screen, it never touches a vehicle that another player is in.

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

If something takes too long, use **Cancel safely** in the app instead of deleting the vehicle.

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

## For developers

```text
npm ci --ignore-scripts
npm run verify
```

`npm run verify` runs every check once and builds the package in `dist/`. With BeamNG installed, `python tools/live_run.py` also runs that package in the real game, without a window and with its own user folder.

Read [`AGENTS.md`](AGENTS.md) before changing something, and [Architecture](docs/ARCHITECTURE.md) to find your way around. More: [UI protocol](docs/UI_PROTOCOL.md), [safety model](docs/SAFETY_MODEL.md), [Vehicle DNA](docs/VEHICLE_DNA.md), [AI behaviors](docs/PLAYGROUND.md), [translations](docs/I18N.md), [test evidence](docs/testing/), [security](SECURITY.md) and [changelog](CHANGELOG.md).

## License

[Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for the required attribution. This is a fan project, not made or endorsed by BeamNG GmbH.
