// Slot positions of a formation in meters around the origin (x right, y ahead).
// Mirrors `offset` in spawnDirector.lua for the default car size, so the small
// drawing in the panel matches what Place all does.
const LATERAL = 3.5
const LONGITUDINAL = 6.3
const COLUMNS = 2
const RADIUS = 14
export const CAR = Object.freeze({ width: 2, length: 4.8 })
export const MAX_SLOTS = 16

const grid = (index, stagger) => {
  const row = Math.floor(index / COLUMNS)
  const shift = stagger && row % 2 === 1 ? LATERAL / 2 : 0
  return [(index % COLUMNS - (COLUMNS - 1) / 2) * LATERAL + shift, LONGITUDINAL * (row + 1)]
}
const behind = index => [0, -LONGITUDINAL * (index + 1)]
const SLOT = Object.freeze({
  // Without a known road width the game side falls back to a single file.
  AUTO_BEST_FIT: behind,
  SINGLE_FILE_BEHIND: behind,
  SINGLE_FILE_AHEAD: index => [0, LONGITUDINAL * (index + 1)],
  GRID: index => grid(index, false),
  SIDE_BY_SIDE_GRID: index => grid(index, false),
  STAGGERED_GRID: index => grid(index, true),
  LINE: (index, count) => [(index + 1 - (count + 1) / 2) * LATERAL, LONGITUDINAL],
  SPLIT_LEFT_RIGHT: index => [(index % 2 ? 1 : -1) * LATERAL * Math.ceil((index + 1) / 2), 0],
  RADIAL: (index, count) => {
    const angle = index * Math.PI * 2 / count
    return [Math.cos(angle) * RADIUS, Math.sin(angle) * RADIUS]
  },
})

const count = value => Math.max(1, Math.min(MAX_SLOTS, Math.floor(Number(value) || 1)))
export function formationSlots(mode, opponents) {
  const total = count(opponents)
  return Array.from({ length: total }, (_, index) => (SLOT[mode] || behind)(index, total))
}

const rect = ([x, y], size) =>
  `M${(x - size / 2).toFixed(1)} ${(-y - CAR.length / 2).toFixed(1)}h${size}v${CAR.length}h-${size}z`

// All opponents are one path: the drawing costs the same with 3 cars or 16.
export function formationDrawing(mode, opponents) {
  const slots = formationSlots(mode, opponents)
  const xs = [0, ...slots.map(slot => slot[0])]
  const ys = [0, ...slots.map(slot => -slot[1])]
  const middle = values => (Math.min(...values) + Math.max(...values)) / 2
  const width = Math.max(26, Math.max(...xs) - Math.min(...xs) + CAR.width + 2)
  const height = Math.max(20, Math.max(...ys) - Math.min(...ys) + CAR.length + 2)
  // A long formation is drawn small, so its cars get wider to stay visible,
  // up to what fits beside a neighbour.
  const alone = xs.every(x => x === 0)
  const size = Number(Math.min(alone ? 7 : 2.9, Math.max(CAR.width, height * .055)).toFixed(1))
  return {
    viewBox: [middle(xs) - width / 2, middle(ys) - height / 2, width, height].map(value => value.toFixed(1)).join(" "),
    cars: slots.map(slot => rect(slot, size)).join(""),
    origin: rect([0, 0], size),
  }
}
