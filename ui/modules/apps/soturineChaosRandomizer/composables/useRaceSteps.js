import { computed } from "vue"
import { isActiveAI } from "../services/raceProtocol.js"

export const RACE_STEPS = Object.freeze(["setup", "formation", "behavior", "start"])

// The four steps of an event and which of them are already done.
export function useRaceSteps(stores) {
  const layout = stores.uiLayout.state
  const { t } = stores.i18n
  const lineup = computed(() => stores.race.state.lineup?.current)
  const summary = computed(() => lineup.value?.summary || {})
  const done = computed(() => ({
    setup: Number(summary.value.generationReady || 0) > 0 && lineup.value?.generationState !== "lineup_processing",
    formation: Number(summary.value.positioned || 0) > 0,
    behavior: Boolean(stores.race.state.aiOptions.behaviorPreset),
    start: (stores.race.state.aiDirector?.vehicles || []).some(isActiveAI),
  }))
  const steps = computed(() => RACE_STEPS.map((value, index) => ({
    value, number: index + 1, label: t(`race.${value}`), done: done.value[value],
  })))
  const go = value => { layout.raceStep = value }
  return { steps, done, go }
}
