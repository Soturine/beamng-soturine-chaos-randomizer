const objectType = value => {
  if (value === null) return "null"
  if (Array.isArray(value)) return "array"
  return typeof value
}
const hasOwn = (value, key) => Object.prototype.hasOwnProperty.call(value, key)

const managedEntry = (value, fallbackHandle) => {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null
  const handle = value.handle ?? fallbackHandle
  if (handle === undefined || handle === null || String(handle).length === 0) return null
  return { ...value, handle: String(handle) }
}

// An empty Lua table is encoded as {}, so an empty list arrives as an object.
const listOf = value => Array.isArray(value) ? value
  : value && typeof value === "object" ? Object.values(value) : []

const normalizeAIDirector = value => {
  const director = value && typeof value === "object" && !Array.isArray(value) ? value : {}
  const capabilities = director.capabilities || {}
  return {
    ...director,
    vehicles: listOf(director.vehicles),
    capabilities: {
      ...capabilities,
      supportedModes: listOf(capabilities.supportedModes),
      quickPresets: listOf(capabilities.quickPresets),
    },
  }
}

const garageEntry = (value, fallbackId) => {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null
  const id = value.id ?? fallbackId
  if (id === undefined || id === null || String(id).length === 0) return null
  return { ...value, id: String(id) }
}

const previewSlot = (value, fallbackSlot) => {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null
  const slot = value.slot ?? fallbackSlot
  const slotId = value.slotId ?? (slot !== undefined ? String(slot) : undefined)
  if (slot === undefined && slotId === undefined) return null
  return { ...value, slot, slotId }
}

export function normalizePreviewSlots(value, report = () => {}, path = "racePreview.slots") {
  if (value === undefined || value === null) return []
  if (Array.isArray(value)) {
    const normalized = value.map(entry => previewSlot(entry)).filter(Boolean)
    if (normalized.length !== value.length) {
      report({ code: "invalid_state_shape", path, receivedType: "array_with_invalid_entries" })
    }
    return normalized
  }
  if (typeof value === "object") {
    report({ code: "normalized_state_shape", path, receivedType: "object_map" })
    return Object.keys(value).sort((left, right) => left.localeCompare(right, undefined, { numeric: true }))
      .map(key => previewSlot(value[key], Number.isFinite(Number(key)) ? Number(key) : key))
      .filter(Boolean)
  }
  report({ code: "invalid_state_shape", path, receivedType: objectType(value) })
  return []
}

const normalizePreview = (value, report, path) => {
  if (!value || typeof value !== "object" || Array.isArray(value)) return value ?? null
  return { ...value, slots: normalizePreviewSlots(value.slots, report, `${path}.slots`) }
}

export function normalizeGarageEntries(value, report = () => {}) {
  if (value === undefined || value === null) return []

  if (Array.isArray(value)) {
    const normalized = value.map(entry => garageEntry(entry)).filter(Boolean)
    if (normalized.length !== value.length) {
      report({ code: "invalid_state_shape", path: "garage.entries", receivedType: "array_with_invalid_entries" })
    }
    return normalized
  }

  if (typeof value === "object") {
    report({ code: "normalized_state_shape", path: "garage.entries", receivedType: "object_map" })
    return Object.keys(value)
      .sort((left, right) => left.localeCompare(right))
      .map(key => garageEntry(value[key], key))
      .filter(Boolean)
  }

  report({ code: "invalid_state_shape", path: "garage.entries", receivedType: objectType(value) })
  return []
}

export function normalizeGarageState(value, report = () => {}) {
  const garage = value && typeof value === "object" && !Array.isArray(value) ? value : {}
  return { ...garage, entries: normalizeGarageEntries(garage.entries, report) }
}

export function normalizeManagedVehicles(value, report = () => {}) {
  if (value === undefined || value === null) return []

  if (Array.isArray(value)) {
    const normalized = value.map(entry => managedEntry(entry)).filter(Boolean)
    if (normalized.length !== value.length) {
      report({ code: "invalid_state_shape", path: "spawnDirector.managed", receivedType: "array_with_invalid_entries" })
    }
    return normalized
  }

  if (typeof value === "object") {
    report({ code: "normalized_state_shape", path: "spawnDirector.managed", receivedType: "object_map" })
    return Object.keys(value)
      .sort((left, right) => left.localeCompare(right))
      .map(key => managedEntry(value[key], key))
      .filter(Boolean)
  }

  report({ code: "invalid_state_shape", path: "spawnDirector.managed", receivedType: objectType(value) })
  return []
}

export function normalizeRaceState(value, report = () => {}) {
  const race = value && typeof value === "object" && !Array.isArray(value) ? value : {}
  const spawnDirector = race.spawnDirector && typeof race.spawnDirector === "object"
    ? race.spawnDirector
    : {}
  const normalizedSpawnDirector = { ...spawnDirector }
  if (hasOwn(spawnDirector, "managed")) {
    normalizedSpawnDirector.managed = normalizeManagedVehicles(spawnDirector.managed, report)
  }
  // A sparse Race diff (e.g. only racePreview) must not wipe spawnDirector.
  const normalized = hasOwn(race, "spawnDirector") ? { ...race, spawnDirector: normalizedSpawnDirector } : { ...race }
  if (hasOwn(race, "aiDirector")) normalized.aiDirector = normalizeAIDirector(race.aiDirector)
  if (hasOwn(race, "racePreview")) normalized.racePreview = normalizePreview(race.racePreview, report, "racePreview")
  return normalized
}

export function normalizeFullState(value, report = () => {}) {
  const state = value && typeof value === "object" && !Array.isArray(value) ? value : {}
  const spawnDirector = state.spawnDirector && typeof state.spawnDirector === "object"
    ? state.spawnDirector
    : {}
  return {
    ...state,
    garage: normalizeGarageState(state.garage, report),
    racePreview: normalizePreview(state.racePreview, report, "racePreview"),
    aiDirector: normalizeAIDirector(state.aiDirector),
    spawnDirector: {
      ...spawnDirector,
      managed: normalizeManagedVehicles(spawnDirector.managed, report),
    },
  }
}

export function normalizeDomainPayload(domain, payload, report = () => {}) {
  if (domain === "garage") return normalizeGarageState(payload, report)
  if (domain === "race") return normalizeRaceState(payload, report)
  return payload
}
