<template>
  <section class="scr-panel" aria-labelledby="scr-garage-title">
    <h2 id="scr-garage-title" class="scr-sr-only">{{ t('nav.garage') }}</h2>
    <SegmentedControl v-model="layout.garageSection" :label="t('nav.garage')" :items="sections" />
    <template v-if="layout.garageSection === 'saved'">
      <form class="scr-save-row" @submit.prevent="save">
        <input v-model="dnaName" :aria-label="t('garage.name')" :placeholder="t('garage.namePlaceholder')" maxlength="128" />
        <button type="submit" class="is-hot" :disabled="core.busy">{{ t('garage.saveCurrent') }}</button>
      </form>
      <GarageToolbar v-if="entries.length || filtered" />
      <LoadingState v-if="garage.loaded === false && garage.loadStatus !== 'failed'" :message="t('garage.loading')" />
      <ErrorState v-else-if="garage.loadStatus === 'failed'" :message="t('garage.loadFailed')" />
      <EmptyState v-else-if="!entries.length" :message="t(filtered || Number(garage.total || 0) > 0 ? 'garage.emptyFiltered' : 'garage.emptySaved')" />
      <GarageGrid v-else :entries="entries" :selected-id="garage.selectedId" :busy="core.busy"
        @select="select" @use="entry => restore(entry)" @favorite="toggleFavorite" />
      <footer v-if="Number(garage.pageCount || 1) > 1" class="scr-pagination">
        <button type="button" :disabled="garage.page <= 0" @click="page(-1)">{{ t('common.previous') }}</button>
        <span>{{ t('garage.page', { page: (garage.page || 0) + 1, pages: garage.pageCount }) }}</span>
        <button type="button" :disabled="garage.page >= garage.pageCount - 1" @click="page(1)">{{ t('common.next') }}</button>
      </footer>
    </template>
    <VehicleDNACompare v-else-if="layout.garageSection === 'compare'" />
    <VehicleDNAImportExport v-else />
    <VehicleDNADetails @close="garage.details = null" />
  </section>
</template>

<script setup>
import { computed, ref } from "vue"
import { useStores } from "../../stores/index.js"
import { DEFAULT_SAVED_NAME } from "../../services/humanLabels.js"
import { useGarage } from "../../composables/useGarage.js"
import SegmentedControl from "../common/SegmentedControl.vue"
import LoadingState from "../common/LoadingState.vue"
import ErrorState from "../common/ErrorState.vue"
import EmptyState from "../common/EmptyState.vue"
import GarageToolbar from "./GarageToolbar.vue"
import GarageGrid from "./GarageGrid.vue"
import VehicleDNADetails from "./VehicleDNADetails.vue"
import VehicleDNACompare from "./VehicleDNACompare.vue"
import VehicleDNAImportExport from "./VehicleDNAImportExport.vue"

const stores = useStores()
const core = stores.core.state
const layout = stores.uiLayout.state
const { t } = stores.i18n
const { garage, entries, filtered, restore, toggleFavorite, page } = useGarage(stores)
const dnaName = ref("")
const sections = computed(() => ["saved", "compare", "share"].map(value => ({ value, label: t(`garage.${value}`) })))

function save() {
  stores.command.send("saveVehicleDNA", [dnaName.value.trim() || DEFAULT_SAVED_NAME])
  dnaName.value = ""
}
function select(entry) {
  garage.selectedId = entry.id
  stores.command.send("getVehicleDNADetails", [entry.id])
}
</script>
