<template>
  <div class="scr-toolbar">
    <input type="search" :value="query.search || ''" :placeholder="t('garage.search')" @input="debouncedQuery({ search: $event.target.value })" />
    <ScrSelect
      :model-value="query.filter || 'all'"
      :aria-label="t('garage.filter')"
      :items="filterItems"
      @update:model-value="value => queryNow({ filter: value })"
    />
  </div>
</template>

<script setup>
import { computed, onUnmounted } from "vue"
import { useStores } from "../../stores/index.js"
import ScrSelect from "../common/ScrSelect.vue"

const stores = useStores()
const query = stores.garage.state.query || {}
const { t } = stores.i18n
let timer = null
const filterItems = computed(() => [
  { value: "all", label: t("garage.filterAll") },
  { value: "favorites", label: t("garage.favorite") },
  { value: "pinned", label: t("garage.pin") },
])
function queryNow(patch) { stores.command.send("setVehicleDNAQuery", [{ ...(stores.garage.state.query || {}), ...patch }]) }
function debouncedQuery(patch) { clearTimeout(timer); timer = setTimeout(() => queryNow(patch), 220) }
onUnmounted(() => clearTimeout(timer))
</script>
