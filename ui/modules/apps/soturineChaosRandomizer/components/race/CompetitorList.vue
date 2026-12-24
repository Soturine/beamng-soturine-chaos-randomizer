<template>
  <section>
    <div class="scr-list-head">
      <h3>{{ plural('race.competitors', competitors.length) }}</h3>
      <button v-if="competitors.length" type="button" class="is-link" :aria-expanded="String(technical)" @click="technical = !technical">{{ t('common.technicalDetails') }}</button>
    </div>
    <EmptyState v-if="!competitors.length" :message="t('race.noLineup')" />
    <div v-else class="scr-competitor-list" v-bng-scoped-nav="{ type: 'container' }">
      <CompetitorCard v-for="competitor in competitors" :key="competitor.competitorId || competitor.id || competitor.index" :competitor="competitor" :technical="technical"
        @move="move" @failure="failure" @remove="remove" @rename="rename" />
    </div>
  </section>
</template>
<script setup>
import { computed, ref } from "vue"
import { vBngScopedNav } from "@/common/directives"
import { useStores } from "../../stores/index.js"
import EmptyState from "../common/EmptyState.vue"
import CompetitorCard from "./CompetitorCard.vue"
const stores = useStores()
const { t, plural } = stores.i18n
// One switch for the whole list keeps each car to a single line.
const technical = ref(false)
const place = item => Number(item.position || item.index)
const competitors = computed(() => [...(stores.race.state.lineup?.current?.competitors || [])].sort((left, right) => place(left) - place(right)))
const move = (item, delta) => stores.command.send("reorderLineupCompetitor", [item.index, Math.max(1, Math.min(competitors.value.length, place(item) + delta))])
const failure = (item, action) => stores.command.send("resolveLineupFailure", [item.index, action])
const remove = item => stores.command.send("removeManagedVehicle", [item.managedHandle])
const rename = (item, value) => stores.command.send("renameLineupCompetitor", [item.index, value])
</script>
