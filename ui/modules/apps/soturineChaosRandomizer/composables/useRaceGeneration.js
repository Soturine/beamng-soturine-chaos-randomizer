import { computed } from "vue"
import { effectivePolicy, policyConflict } from "../services/racePolicy.js"

// Everything about creating the cars of an event, shared by both view sizes.
export function useRaceGeneration(stores) {
  const options = stores.race.state.options
  const { t } = stores.i18n
  const current = computed(() => stores.race.state.lineup?.current)
  const summary = computed(() => current.value?.summary || {})
  const totalVehicles = computed(() => Math.max(2, Number(options.count || 4)))
  const playerParticipates = computed(() => options.participationMode === "player")
  const plannedOpponents = computed(() => Math.max(1, Number(summary.value.plannedOpponents
    ?? (totalVehicles.value - (playerParticipates.value ? 1 : 0)))))
  const generating = computed(() => current.value?.generationState === "lineup_processing")
  const ready = computed(() => !generating.value && Number(summary.value.generationReady || 0) > 0)
  const conflict = computed(() => policyConflict(effectivePolicy(options, stores.race.state.lineup?.presetPolicies)))
  const configurationSummary = computed(() => t(
    playerParticipates.value ? "race.configSummaryPlayer" : "race.configSummarySpectator",
    { total: totalVehicles.value, opponents: plannedOpponents.value },
  ))
  function update(field, value) {
    options[field] = value
    return stores.command.send("updateUIPreferences", [{ race: { [field]: value } }])
  }
  function generate() {
    const episodeSeed = String(options.episodeSeed || "").trim()
    return stores.command.send("createChaosLineup", [{ ...options, episodeSeed, seedIntent: episodeSeed ? "explicit" : "new" }])
  }
  function repeat() {
    if (!current.value?.episodeSeed) return false
    return stores.command.send("createChaosLineup", [{
      ...options, episodeSeed: current.value.episodeSeed, seedIntent: "repeat", repeatOfLineupId: current.value.id,
    }])
  }
  const cancel = () => stores.command.send("cancelRaceGeneration")
  return {
    options, current, summary, totalVehicles, playerParticipates, plannedOpponents, generating, ready,
    conflict, configurationSummary, update, generate, repeat, cancel,
  }
}
