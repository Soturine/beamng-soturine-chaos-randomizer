import { computed, onUnmounted } from "vue"
import { formationRuntimeName } from "../services/raceProtocol.js"

// Preview and placement commands shared by the normal and the compact view.
export function useFormation(stores) {
  const core = stores.core.state
  const options = stores.race.state.placementOptions
  const raceOptions = stores.race.state.options
  const director = computed(() => stores.race.state.spawnDirector || {})
  const summary = computed(() => stores.race.state.lineup?.current?.summary || {})
  const run = computed(() => director.value.run || {})
  const placementActive = computed(() => run.value.active === true)
  const readyToPlace = computed(() => Number(director.value.placement?.count || 0))
  const previewActive = computed(() => stores.race.state.racePreview?.enabled === true)
  const playerParticipates = computed(() => raceOptions.participationMode === "player")
  const opponents = computed(() => Number(summary.value.plannedOpponents || 0)
    || Math.max(1, Math.max(2, Number(raceOptions.count || 4)) - (playerParticipates.value ? 1 : 0)))
  const positioned = computed(() => Number(summary.value.positioned || 0))
  const allPositioned = computed(() => readyToPlace.value > 0 && positioned.value >= readyToPlace.value)
  // Preview is read-only planning; placement mutates vehicles. They never share a gate.
  const canPreview = computed(() => !placementActive.value)
  const canPlace = computed(() => readyToPlace.value > 0 && !core.busy && !placementActive.value)

  function request(extra = {}) {
    return {
      ...options, ...extra, mode: formationRuntimeName(options.mode),
      participationMode: raceOptions.participationMode || "spectator",
      totalVehicles: Math.max(2, Number(raceOptions.count || 4)),
      plannedOpponents: opponents.value,
    }
  }
  const showPreview = () => stores.command.send("previewLineupSpawn", [request({ previewEnabled: true })])
  const hidePreview = () => stores.command.send("previewLineupSpawn", [{ previewEnabled: false }])
  const togglePreview = () => previewActive.value ? hidePreview() : showPreview()

  // Choices refresh an active preview at once; numeric fields after a short pause.
  let refreshTimer = null
  function changed(field, value, debounced = false) {
    if (field) stores.command.send("updateUIPreferences", [{ race: { [field]: value } }])
    if (!previewActive.value) return
    clearTimeout(refreshTimer)
    refreshTimer = debounced ? setTimeout(showPreview, 350) : null
    if (!debounced) showPreview()
  }
  onUnmounted(() => clearTimeout(refreshTimer))

  function choose(mode) {
    options.mode = mode
    changed("formation", mode)
  }
  function place(variant = "all") {
    const value = request()
    value.spawnAll = variant === "all"
    value.useNextLineupCompetitor = variant === "next"
    value.placementAction = variant
    value.count = variant === "all" ? readyToPlace.value : 1
    return stores.command.send("startLineupSpawn", [value])
  }
  const cancel = () => stores.command.send("cancelLineupSpawn")
  return {
    options, director, summary, run, placementActive, readyToPlace, previewActive, playerParticipates,
    opponents, positioned, allPositioned, canPreview, canPlace, togglePreview, changed, choose, place, cancel,
  }
}
