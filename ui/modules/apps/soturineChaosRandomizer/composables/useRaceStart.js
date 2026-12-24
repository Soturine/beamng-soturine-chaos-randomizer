import { computed } from "vue"
import { isActiveAI } from "../services/raceProtocol.js"
import { useRaceReadiness } from "./useRaceReadiness.js"

// Starting, pausing and stopping the opponents, shared by both view sizes.
export function useRaceStart(stores) {
  const race = stores.race.state
  const readiness = useRaceReadiness(stores)
  const vehicles = computed(() => race.aiDirector?.vehicles || [])
  const active = computed(() => vehicles.value.filter(isActiveAI))
  const running = computed(() => active.value.length > 0)
  const canPause = computed(() => active.value.some(vehicle => vehicle.status !== "paused"))
  const canResume = computed(() => active.value.some(vehicle => vehicle.status === "paused"))
  const behavior = computed(() => race.aiOptions.behaviorPreset || "")
  const canStart = computed(() => !readiness.blocked.value && Boolean(behavior.value) && !stores.core.state.busy)
  const start = () => stores.command.send("startAIQuickPreset", [behavior.value])
  const send = command => stores.command.send(command)
  return { ...readiness, vehicles, running, canPause, canResume, behavior, canStart, start, send }
}
