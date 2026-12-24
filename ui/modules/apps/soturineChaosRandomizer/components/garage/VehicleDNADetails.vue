<template>
  <DetailsPanel :open="!!entry" :title="entry ? nameOf(entry) : t('common.details')" mode="drawer" @close="$emit('close')">
    <template v-if="entry">
      <div class="scr-dna-hero">
        <ThumbnailViewer :entry="entry" />
        <div>
          <small>{{ vehicleSummary(entry, t) }}</small>
          <button type="button" class="is-hot" :disabled="busy" @click="restore(entry)">{{ t('garage.use') }}</button>
          <button type="button" :aria-pressed="entry.favorite === true" @click="toggleFavorite(entry)">★ {{ t('garage.favorite') }}</button>
        </div>
      </div>

      <section class="scr-detail-group">
        <h4>{{ t('garage.createVariation') }}</h4>
        <div class="scr-segments">
          <button v-for="strength in ['small', 'medium', 'wild']" :key="strength" type="button" :disabled="busy" @click="send('mutateVehicleDNA', [strength, {}])">{{ t(`garage.variation.${strength}`) }}</button>
        </div>
      </section>

      <details class="scr-card scr-progressive">
        <summary>{{ t('garage.editInfo') }}</summary>
        <MetadataEditor :entry="entry" />
      </details>
      <details class="scr-card scr-progressive">
        <summary>{{ t('garage.moreActions') }}</summary>
        <div class="scr-actions">
          <button type="button" :disabled="busy" @click="restore(entry, 'compatible')">{{ t('garage.restoreCompatible') }}</button>
          <button type="button" :disabled="busy" @click="send('replayVehicleDNAGeneration', ['original'])">{{ t('garage.replay') }}</button>
          <button type="button" :disabled="busy" @click="pureSeed">{{ t('garage.pureSeed') }}</button>
          <button type="button" :disabled="busy" @click="stores.command.send('rerollUnlocked', [{ parentDNAId: entry.id }])">{{ t('chaos.rerollUnlocked') }}</button>
          <button type="button" :aria-pressed="entry.pinned === true" @click="send('setVehicleDNAPinned', [entry.pinned !== true])">{{ t('garage.pin') }}</button>
          <button type="button" @click="send('duplicateVehicleDNA')">{{ t('garage.duplicate') }}</button>
          <button type="button" @click="send('captureVehicleDNAThumbnail')">{{ t('garage.thumbnailCapture') }}</button>
          <button type="button" @click="captureNonExact">{{ t('garage.thumbnailNonExact') }}</button>
          <button type="button" @click="send('removeVehicleDNAThumbnail')">{{ t('garage.thumbnailRemove') }}</button>
        </div>
      </details>
      <details class="scr-card scr-progressive">
        <summary>{{ t('common.technicalDetails') }}</summary>
        <div class="scr-tech-grid">
          <span><code>id</code>: {{ entry.id }}</span>
          <span><code>modelKey</code>: {{ entry.modelKey || entry.final?.modelKey }}</span>
          <span><code>seed</code>: {{ entry.generation?.seed || entry.seed }}</span>
          <span><code>lineage depth</code>: {{ entry.lineage?.generation || 0 }}</span>
          <span><code>generatorVersion</code>: {{ entry.generatorVersion || entry.generation?.generatorVersion }}</span>
        </div>
      </details>
      <button type="button" class="is-danger" @click="remove">{{ t('common.delete') }}</button>
    </template>
  </DetailsPanel>
</template>
<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import { useGarage } from "../../composables/useGarage.js"
import { confirmDialog } from "../../services/dialogs.js"
import { vehicleSummary } from "../../services/humanLabels.js"
import DetailsPanel from "../common/DetailsPanel.vue"
import ThumbnailViewer from "./ThumbnailViewer.vue"
import MetadataEditor from "./MetadataEditor.vue"
defineEmits(["close"])
const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const { nameOf, restore, toggleFavorite } = useGarage(stores)
const entry = computed(() => stores.garage.state.details?.entry || null)
const busy = computed(() => stores.core.state.busy)
const send = (command, args = []) => stores.command.send(command, [entry.value.id, ...args])
const ask = (key, message, values) => confirmDialog(layout, t(key), t(message, values))
async function pureSeed() { if (await ask("garage.pureSeed", "garage.pureSeedConfirm")) send("pureSeedReplayVehicleDNA") }
async function captureNonExact() {
  if (await ask("garage.thumbnailNonExact", "garage.thumbnailNonExactConfirm")) send("captureVehicleDNAThumbnail", [{ allowNonExact: true }])
}
async function remove() { if (await ask("common.delete", "garage.deleteConfirm", { name: nameOf(entry.value) })) send("deleteVehicleDNA") }
</script>
