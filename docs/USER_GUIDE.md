# User guide

## Find your way

The app has three tabs: Chaos, Garage and Events. The gear opens the settings;
press it again to go back. The arrow beside it switches to the compact version,
which has every tab and every step of an event. Drag the edge of the app in
BeamNG's UI Apps editor to resize it.

The app uses the language of the game. To choose another one, press the gear;
the language is the first setting.

## Start an operation

Open the Chaos tab and choose Random Car, Scramble, or Full Random. The app shows the logical target, current concrete candidate, phase, readback, coverage, recovery, and progress. Normal operation should not require pausing.

- Use **Random Car** for a complete installed configuration with no part scramble.
- Use **Scramble** to mutate the current vehicle.
- Use **Full Random** for replacement followed by the full mutation pipeline.
- Use **Cancel** at any time; cancellation invalidates pending callbacks and releases Busy after bounded rollback/cleanup.

## Chaos and seeds

Chaos controls how many eligible items are selected and how broadly values move. At 100, every unlocked, valid, supported item is processed or classified with an explicit reason. A changed count may be lower than a processed count when the game clamps or only one value exists.

Random seed mode generates fresh entropy. Fixed mode reuses the entered seed. Reproducibility depends on the same BeamNG build, mounted content, starting vehicle, settings, and generator contract.

## Safety and fuel

Protect Critical Parts is conservative metadata protection, not a drivability guarantee. Combustion fuel tanks are verified at no less than 10% capacity. Batteries, N2O, air, hydraulic, and unknown storages are not modified by that floor.

## Garage

Save keeps the car made by the last operation. If that car could not be
captured, Save is unavailable and says why; it never stores an earlier car.
Restore Exact brings back the same parts, tuning and paint, or tells you what is
missing. The library holds up to 100 cars or 8 MB, about 75 randomized cars.

## Race, step by step

1. **Cars.** Choose how many opponents and a preset, then Generate. You can stay
   in your car; opponents are made one at a time. *Balanced* leaves out trailers,
   props and heavy machinery. *Custom* lets you allow heavy machinery.
2. **Formation.** Choose a drawing, then press Place all once. Show preview marks
   the places on the ground first.
3. **Behavior.** Follow, Convoy, Chase, Flee, Traffic, Roam, Swarm, Destination,
   Route or Recorded route. For a recorded route, drive your own car with
   *Record my route* first, for more than a few meters.
4. **Start.** Each opponent shows its status, lap, progress and finishing place.
   With Loop they keep going, and laps
   are counted, until you stop them. Without Loop they finish in order.

An opponent that you or another player enters is yours: its AI stops, and Remove,
Position All and Regenerate leave it alone.

See the [feature guides](features/), [installation](INSTALLATION.md), and [troubleshooting](TROUBLESHOOTING.md).
