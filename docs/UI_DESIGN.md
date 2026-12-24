# UI design

## Rules since v0.9.0

- Each screen has one orange button: the next thing to do. Everything else is
  quiet.
- Three tabs. The gear opens the settings and, pressed again, returns to the
  last tab.
- Events are a path of four numbered steps, the same in normal and compact mode.
- Formations are chosen from drawings with the real number of cars. All cars
  are one SVG path, so 16 cost the same as 3.
- A garage card has a picture, a name and one button. Rating, notes, variants,
  export and technical data are in its details.
- Compact mode has its own component for every tab and step
  (`components/compact/`), and shares its logic with the normal view through
  `composables/`.
- Text is centered with extra space above it, because the game's Overpass font
  sits high in its line (`--scr-optical`).

## v0.7.9 Events and AppHost geometry

The normal navigation label is Events. Its stepper is Setup, Formation,
Behavior and Start. Simple AI presets precede an advanced disclosure containing
destination, route, speed, aggression and recovery controls. Technical IDs
remain in Details.

The normal child shell follows useful content height by default and preserves
safe per-tab minima. A later explicit user-sized AppHost is retained and may
use the available height; tab content measurements never become a new user
preference. Measured parent-container width selects content density. No private
host resize API or global viewport breakpoint is used. Compact mode has
dedicated tab content and geometry. Preview is called visible only after a
successful marker frame. Selection controls and smart-select descendants are
width-bounded, so a translated Participation label cannot enlarge or escape the
measured AppHost container.

The app is a native Runtime UI Vue HUD App with the tabs **Chaos**, **Garage**
and **Events**, and **Settings** behind the gear. The backend remains available if a
single view fails.

## Information hierarchy

Primary actions and current outcome appear first. Advanced policy, raw
diagnostics, technical IDs, and uncommon recovery actions use progressive
disclosure. Normal screens use human model, configuration, lock, phase, and
failure labels; paths and internal keys are restricted to developer/details
areas.

The global Details action is rendered only for a concrete result and opens one
shared operation drawer. Preview fallback lists placement order when no world
renderer exists. Compatibility notice is localized, dismissible and absent in
ordinary supported single-player state.

Responsive decisions use the measured app container width, not the game window.
The required 320–720 px range maps to narrow, medium, and wide content classes;
BeamNG AppHost remains the sole owner of persisted outer placement.

## Selection controls

All dropdown behavior goes through `ScrSelect`, a thin adapter over BeamNG's
official `BngSmartSelect`. It accepts primitive or `{value,label}` options,
normalizes values, emits one change, supports disabled/empty states, keyboard
and controller navigation, and lets the host component manage focus and
selected-item scrolling. There are no native HTML `<select>` controls.

## Failure isolation and status

Error boundaries wrap the app, active tab, and failure-prone Race steps. A
boundary keeps the shell/navigation mounted, exposes a localized retry and
copy-diagnostics action, and does not replay a command automatically. Status
records are scoped by view/operation, deduplicated, expiring, and cleared on
supersession or teardown. Backend codes and structured progress are translated
only at presentation time.

## Compact presentation

Compact mode changes body content, spacing, and the app's requested internal
geometry for every tab. Each tab has bounded compact and expanded metrics;
switching tab, locale, Details, or remount recomputes them without accumulating
observers or timers. BeamNG's AppHost owns the outer saved frame, scalable
metrics, alignment, and safe areas. The child app does not call a private host
resize API, so live outer-frame behavior remains an owner validation case.

Chaos keeps its three actions, the level and undo. The garage steps through the
saved cars. Events keep their four steps, each with a picker and its actions.
Settings keep the language and a button that opens the rest.

## Accessibility and input

- Semantic buttons, labels, headings, status regions, and focus-visible styles
  support keyboard use and assistive interpretation.
- UINav/controller direction and Back are delegated through supported Runtime
  UI components and directives.
- An unfocused HUD must not capture steering/gamepad input; interaction mode is
  explicit.
- Layout tolerates UI scale, alignment, localization expansion, and safe zones.
- Color is not the sole signal for busy, warning, failure, or completion.

The automated mounted suite covers boundary failure, every select adapter, 50
compact cycles, 100 mount cycles, locale changes, status lifecycle, focus, and
synthetic local-response latency. Safe areas, host scaling, and real controller
behavior remain **Pending owner validation**.
