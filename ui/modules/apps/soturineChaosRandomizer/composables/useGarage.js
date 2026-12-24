import { computed } from "vue"
import { confirmDialog } from "../services/dialogs.js"
import { vehicleDisplayName } from "../services/humanLabels.js"
import { normalizeGarageEntries } from "../services/stateNormalizer.js"

// Saved cars and the actions shared by the garage, its details and the compact view.
export function useGarage(stores) {
  const garage = stores.garage.state
  const { t } = stores.i18n
  const entries = computed(() => normalizeGarageEntries(garage.entries))
  const total = computed(() => Number(garage.total ?? entries.value.length) || entries.value.length)
  const filtered = computed(() => Boolean(garage.query?.search) || (garage.query?.filter || "all") !== "all")
  const nameOf = entry => entry ? vehicleDisplayName(entry, t) : ""

  async function restore(entry, mode = "exact") {
    if (!entry) return
    await stores.command.send("preflightVehicleDNA", [entry.id, mode])
    const label = t(mode === "exact" ? "garage.use" : "garage.restoreCompatible")
    if (await confirmDialog(stores.uiLayout.state, label, t("garage.useConfirm", { name: nameOf(entry) }))) {
      stores.command.send("restoreVehicleDNA", [entry.id, mode, mode === "compatible"])
    }
  }
  const toggleFavorite = entry => stores.command.send("setVehicleDNAFavorite", [entry.id, entry.favorite !== true])
  const page = delta => stores.command.send("setVehicleDNAPage", [Math.max(0, Number(garage.page || 0) + delta)])
  return { garage, entries, total, filtered, nameOf, restore, toggleFavorite, page }
}
