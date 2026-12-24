# Roadmap

This file contains future work only. Completed behavior and release evidence
belong in [CHANGELOG.md](CHANGELOG.md) and [versioned testing](docs/testing/).

## After the 0.41 owner session

- Promote the headless evidence of v0.8.0 to owner evidence with the published
  ZIP: HUD App on screen, controller, renderers and a long session.
- Promote split-screen protection to live evidence with two physical players.
- Qualify the Starlander (4x4 and 6x6) and North Cascades, whose road graph and
  slopes nobody has tried with Race.
- Decide which tuning is a driver preference that Scramble should leave alone,
  such as force-feedback strength.

## Next

- Split `raceCoordinator` once the Race flow has more live coverage.
- Catalogs for Russian, Polish, German, French, Turkish, Simplified Chinese,
  Ukrainian, Czech and Swedish, each one reviewed by a speaker.
- A separately validated BeamMP adapter for discovery, server authority and
  replication; today the mod only refuses what it cannot prove it owns.
- Store a part once in Vehicle DNA instead of also listing it as a dependency.

## Later

- Execute larger property/fault campaigns without raising interactive budgets.
- Expand verified compatibility only when owner-supplied live artifacts exist.
- Evaluate additional Runtime UI host capabilities through public BeamNG APIs.
- Improve Garage and Race authoring workflows while preserving data schemas and
  deterministic replay.
- Build Pega-Pega/Tag (contact detection and a playground state machine) only after
  Race P0, gentle-contact behavior and exact-package live gates pass. Group Tag,
  Infection, Hot Potato and team modes remain later work.

These items are not implemented or promised for a particular date.
