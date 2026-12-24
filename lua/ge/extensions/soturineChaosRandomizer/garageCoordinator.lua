-- The Garage: Vehicle DNA library, metadata, sharing, packages, thumbnails and
-- the read-only registry preflight. Applying a DNA to a vehicle is not here.

local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNA = require("ge/extensions/soturineChaosRandomizer/vehicleDNA")
local vehicleDNACompare = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompare")
local vehicleDNACompatibility = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompatibility")
local vehicleDNAFingerprint = require("ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint")
local vehicleDNAGallery = require("ge/extensions/soturineChaosRandomizer/vehicleDNAGallery")
local vehicleDNAImport = require("ge/extensions/soturineChaosRandomizer/vehicleDNAImport")
local vehicleDNANormalizer = require("ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer")
local vehicleDNAPackage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAPackage")
local vehicleDNASchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")

local M = {}

function M.create(ctx)
  local C = {}
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local initialize = ctx.initialize
  local rebuildIndex = ctx.rebuildIndex
  local setResult = ctx.setResult
  local publishState = ctx.publishState
  local runAction = ctx.runAction
  local extensionVersion = ctx.extensionVersion

  local function persistDNALibrary(candidate, successCode, successMessage)
    local normalized, validationError = vehicleDNAStorage.normalizeLibrary(candidate, runtime.settings.dnaLibraryLimit)
    if not normalized then
      setResult(false, validationError, "Vehicle DNA library validation failed")
      publishState()
      return false
    end
    if type(adapter.saveDNALibrary) ~= "function" or not runtime.capabilities.dnaWrite then
      setResult(false, "dna_storage_unavailable", "Vehicle DNA persistence is unavailable")
      publishState()
      return false
    end
    local ok, writeResult = adapter.saveDNALibrary(normalized, runtime.dna.library)
    if not ok then
      setResult(false, writeResult.code, writeResult.message, writeResult.context)
      if writeResult.code == "dna_storage_recovered" then runtime.dna.loadStatus = "last_known_good_recovered" end
      publishState()
      return false
    end
    local okRead, readback = adapter.loadDNALibrary()
    local verified, readError
    if okRead and util.deepEqual(readback, normalized, util.FILE_PRECISION) then verified = normalized -- already validated
    elseif okRead then verified, readError = vehicleDNAStorage.normalizeLibrary(readback, runtime.settings.dnaLibraryLimit) end
    if not verified then
      setResult(false, "dna_storage_readback_failed", "Vehicle DNA library persisted but could not be verified", {reason = readError})
      publishState()
      return false
    end
    runtime.dna.library = verified
    runtime.dna.loaded = true
    runtime.dna.loadStatus = "primary_verified"
    setResult(true, successCode, successMessage, writeResult)
    publishState()
    return true
  end

  function C.saveVehicleDNA(name)
    initialize()
    if runtime.state.busy then setResult(false, "busy", "Wait for the current operation before saving Vehicle DNA"); publishState(); return false end
    if not runtime.dna.pending then setResult(false, "dna_capture_unavailable", "Complete an operation before saving Vehicle DNA"); publishState(); return false end
    local entry = util.deepCopy(runtime.dna.pending)
    if type(name) == "string" and name ~= "" then entry.name = vehicleDNA.safeName(name, entry.name) end
    local updated, err, id = vehicleDNAStorage.add(runtime.dna.library, entry)
    if not updated then setResult(false, err, "Vehicle DNA could not be added to the library"); publishState(); return false end
    if persistDNALibrary(updated, "dna_saved", "Vehicle DNA saved") then
      runtime.dna.pending = nil
      runtime.dna.selectedId = id
      publishState()
      return true
    end
    return false
  end

  function C.setVehicleDNAPage(page)
    initialize()
    local _, total = vehicleDNAStorage.summaries(runtime.dna.library, 0, 1)
    local maximum = math.max(0, math.ceil(total / runtime.dna.pageSize) - 1)
    runtime.dna.page = math.max(0, math.min(maximum, math.floor(tonumber(page) or 0)))
    publishState()
    return true
  end

  function C.deleteVehicleDNA(id)
    initialize()
    if runtime.state.busy then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    local updated, err = vehicleDNAStorage.remove(runtime.dna.library, id)
    if not updated then setResult(false, err, "Vehicle DNA entry was not found"); publishState(); return false end
    if runtime.dna.selectedId == id then runtime.dna.selectedId = nil end
    local persisted = persistDNALibrary(updated, "dna_deleted", "Vehicle DNA deleted")
    if persisted and entry and entry.thumbnail and entry.thumbnail.kind == "managed" then
      local removed, removeError = adapter.removeDNAThumbnail(id)
      if not removed then diagnosticsModule.write(runtime.diagnostics, "W", "thumbnail_cleanup_failed", removeError, true) end
    end
    return persisted
  end

  function C.renameVehicleDNA(id, name)
    initialize()
    if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.rename(runtime.dna.library, id, name)
    if not updated then setResult(false, err, "Vehicle DNA could not be renamed"); publishState(); return false end
    return persistDNALibrary(updated, "dna_renamed", "Vehicle DNA renamed")
  end

  function C.setVehicleDNAFavorite(id, favorite)
    initialize()
    if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setFavorite(runtime.dna.library, id, favorite)
    if not updated then setResult(false, err, "Vehicle DNA favorite could not be updated"); publishState(); return false end
    return persistDNALibrary(updated, "dna_favorite_updated", "Vehicle DNA favorite updated")
  end

  local function persistMetadata(updated, err, code, message)
    if not updated then setResult(false, err, message .. " failed"); publishState(); return false end
    return persistDNALibrary(updated, code, message)
  end

  function C.setVehicleDNAPinned(id, pinned)
    initialize(); if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setPinned(runtime.dna.library, id, pinned)
    return persistMetadata(updated, err, "dna_pinned_updated", "Vehicle DNA pin updated")
  end

  function C.setVehicleDNARating(id, rating)
    initialize(); if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setRating(runtime.dna.library, id, rating)
    return persistMetadata(updated, err, "dna_rating_updated", "Vehicle DNA rating updated")
  end

  function C.setVehicleDNATags(id, tags)
    initialize(); if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setTags(runtime.dna.library, id, tags)
    return persistMetadata(updated, err, "dna_tags_updated", "Vehicle DNA tags updated")
  end

  function C.setVehicleDNACollection(id, collection)
    initialize(); if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setCollection(runtime.dna.library, id, collection)
    return persistMetadata(updated, err, "dna_collection_updated", "Vehicle DNA collection updated")
  end

  function C.setVehicleDNANotes(id, notes)
    initialize(); if runtime.state.busy then return false end
    local updated, err = vehicleDNAStorage.setNotes(runtime.dna.library, id, notes)
    return persistMetadata(updated, err, "dna_notes_updated", "Vehicle DNA notes updated")
  end

  function C.duplicateVehicleDNA(id)
    initialize(); if runtime.state.busy then return false end
    local updated, err, newId = vehicleDNAStorage.duplicate(runtime.dna.library, id)
    if not updated then setResult(false, err, "Vehicle DNA duplication failed"); publishState(); return false end
    runtime.dna.selectedId = newId
    return persistDNALibrary(updated, "dna_duplicated", "Vehicle DNA duplicated")
  end

  function C.setVehicleDNAQuery(query)
    initialize()
    query = type(query) == "table" and query or {}
    local filter = {all = true, favorites = true, pinned = true, recent = true, exact = true, partial = true, missing = true}
    local sort = {updated = true, created = true, name = true, rating = true}
    runtime.dna.query = {
      search = type(query.search) == "string" and query.search:sub(1, 128) or "",
      filter = filter[query.filter] and query.filter or "all",
      sort = sort[query.sort] and query.sort or "updated",
      model = type(query.model) == "string" and query.model:sub(1, 256) or "",
      tag = type(query.tag) == "string" and query.tag:sub(1, 64) or "",
      collection = type(query.collection) == "string" and query.collection:sub(1, 80) or "",
    }
    runtime.dna.page = 0
    publishState()
    return true
  end

  function C.getVehicleDNADetails(id)
    initialize()
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local children = {}
    for _, child in ipairs(runtime.dna.library.entries or {}) do
      if child.lineage and child.lineage.parentId == id then children[#children + 1] = vehicleDNAStorage.summary(child) end
    end
    local parent = entry.lineage and entry.lineage.parentId and vehicleDNAStorage.find(runtime.dna.library, entry.lineage.parentId) or nil
    local details = {
      entry = entry,
      parent = parent and vehicleDNAStorage.summary(parent) or nil,
      children = children,
      summary = vehicleDNAStorage.summary(entry),
    }
    runtime.dna.selectedId = id
    runtime.dna.details = details
    adapter.emit("SoturineChaosRandomizerDNADetails", details)
    publishState()
    return details
  end

  function C.compareVehicleDNA(leftId, rightId)
    initialize()
    local left, right = vehicleDNAStorage.find(runtime.dna.library, leftId), vehicleDNAStorage.find(runtime.dna.library, rightId)
    if not left or not right then setResult(false, "dna_not_found", "Both Vehicle DNA entries are required for comparison"); publishState(); return false end
    local started = adapter.clock()
    local comparison, reason = vehicleDNACompare.compare(left, right)
    runtime.performance.compareMs = math.max(0, (adapter.clock() - started) * 1000)
    if not comparison then setResult(false, reason, "Vehicle DNA comparison failed"); publishState(); return false end
    runtime.dna.comparison = comparison
    adapter.emit("SoturineChaosRandomizerDNAComparison", comparison)
    setResult(true, "dna_comparison_ready", comparison.equal and "Vehicle DNA entries are equal" or "Vehicle DNA differences ready", {
      leftId = leftId, rightId = rightId, differenceCount = #comparison.differences,
    })
    publishState()
    return comparison
  end

  function C.importVehicleDNA(value)
    initialize()
    if runtime.state.busy then return false end
    local imported = value
    if type(value) == "table" and value.format == "SoturineVehicleDNAShare" then
      if tonumber(value.shareVersion) ~= 1 or type(value.vehicleDNA) ~= "table" then
        setResult(false, "dna_share_envelope_invalid", "Vehicle DNA share envelope was rejected"); publishState(); return false
      end
      imported = value.vehicleDNA
    end
    local entry, importError = vehicleDNAImport.sanitize(imported)
    if not entry then setResult(false, importError, "Vehicle DNA import was rejected"); publishState(); return false end
    local originId = entry.id
    entry.lineage = util.shallowMerge(entry.lineage or {}, {
      originId = originId, importedAt = os.time(), importStrategy = "validated_json_object",
    })
    local updated, addError, id = vehicleDNAStorage.add(runtime.dna.library, entry)
    if not updated then setResult(false, addError, "Vehicle DNA import could not be stored"); publishState(); return false end
    runtime.dna.selectedId = id
    return persistDNALibrary(updated, "dna_imported", "Vehicle DNA imported")
  end

  function C.exportVehicleDNA(id, writeFile)
    initialize()
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local ok, encoded = adapter.encodeJSON(entry, true)
    if not ok then setResult(false, encoded.code, encoded.message); publishState(); return false end
    runtime.dna.exportText = encoded
    adapter.emit("SoturineChaosRandomizerDNAExport", {text = encoded, format = "legacy-json", bytes = #encoded})
    runtime.dna.selectedId = id
    local details = {copyReady = true, bytes = #encoded}
    if writeFile == true and runtime.capabilities.dnaExportFile then
      local fileOk, fileResult = adapter.exportDNAFile(entry)
      if not fileOk then setResult(false, fileResult.code, fileResult.message, details); publishState(); return false end
      details.file = fileResult
    end
    setResult(true, "dna_export_ready", writeFile and "Vehicle DNA export ready" or "Vehicle DNA JSON ready to copy", details)
    publishState()
    return true
  end

  function C.exportVehicleDNAJson(id, writeFile)
    initialize()
    local started = adapter.clock()
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local envelope = vehicleDNAPackage.envelope(entry)
    local ok, encoded = adapter.encodeJSON(envelope, true)
    if not ok then setResult(false, encoded.code, encoded.message); publishState(); return false end
    runtime.dna.exportText = encoded
    runtime.dna.selectedId = id
    local checksumOk, checksum = adapter.sha256(encoded)
    local details = {copyReady = true, bytes = #encoded, format = ".vdna.json", sha256 = checksumOk and checksum or nil}
    if writeFile == true then
      local fileOk, fileResult = adapter.exportDNAFile(envelope)
      if not fileOk then setResult(false, fileResult.code, fileResult.message, details); publishState(); return false end
      details.file = fileResult
    end
    runtime.performance.exportMs = math.max(0, (adapter.clock() - started) * 1000)
    runtime.dna.sharePreview = {
      id = id, format = ".vdna.json", bytes = #encoded, sha256 = details.sha256,
      dependencies = util.deepCopy(entry.dependencies or {}), privacy = "No mod bytes, scripts, absolute paths, or personal data are included.",
    }
    adapter.emit("SoturineChaosRandomizerDNAExport", {
      text = encoded, format = ".vdna.json", bytes = #encoded, sha256 = details.sha256,
    })
    setResult(true, "dna_json_export_ready", "Vehicle DNA JSON share is ready", details)
    publishState()
    return true
  end

  local function packageSHA(value)
    local ok, digest = adapter.sha256(value)
    return ok and digest or nil
  end

  function C.localImportCompatibility(entry)
    if not runtime.index.valid then
      local ok, indexError = rebuildIndex()
      if not ok then return nil, indexError end
    end
    local availableModIDs = {}
    for _, model in ipairs(runtime.index.models or {}) do
      local raw = model.raw or {}
      local id = raw.modID or raw.modId
      if id ~= nil then availableModIDs[tostring(id)] = true end
    end
    for _, config in ipairs(runtime.index.allConfigs or {}) do
      local raw = config.raw or {}
      local id = raw.modID or raw.modId
      if id ~= nil then availableModIDs[tostring(id)] = true end
    end
    return vehicleDNACompatibility.evaluate(entry, {
      modelsByKey = runtime.index.modelsByKey,
      configs = runtime.index.allConfigs,
      availableModIDs = availableModIDs,
      gameVersion = adapter.getGameVersion(),
      extensionVersion = extensionVersion,
      targetBeamNG = runtime.compatibility.primaryTarget or "unknown",
      generatorVersion = vehicleDNASchema.GENERATOR_VERSION,
    }, "compatible")
  end

  function C.exportVehicleDNAPackage(id)
    initialize()
    if not runtime.capabilities.dnaPackageWrite then
      setResult(false, "vdna_package_export_unavailable", "This BeamNG environment cannot write validated Vehicle DNA packages"); publishState(); return false
    end
    local started = adapter.clock()
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local okVehicle, vehicleJSON = adapter.encodeJSON(vehicleDNAPackage.envelope(entry), true)
    if not okVehicle then setResult(false, vehicleJSON.code, vehicleJSON.message); publishState(); return false end
    local compatibility = runtime.dna.selectedId == id and runtime.dna.preflight or {
      status = "not_evaluated", note = "Run compatibility inspection on the receiving installation.",
    }
    local okCompatibility, compatibilityJSON = adapter.encodeJSON(compatibility, true)
    if not okCompatibility then setResult(false, compatibilityJSON.code, compatibilityJSON.message); publishState(); return false end
    local readme = table.concat({
      "Soturine Vehicle DNA package", "", "Contains metadata only; no mods, JBeam, textures, scripts, or other third-party assets.",
      "Import through Soturine's Chaos Randomizer and inspect dependencies before restoring.", "",
    }, "\n")
    local payloads = {
      ["vehicle.vdna.json"] = vehicleJSON,
      ["compatibility.json"] = compatibilityJSON,
      ["README.txt"] = readme,
    }
    if entry.thumbnail and entry.thumbnail.kind == "managed" and type(adapter.readDNAThumbnail) == "function" then
      local thumbnailOk, thumbnailData = adapter.readDNAThumbnail(id)
      if thumbnailOk and vehicleDNAGallery.pngDimensions(thumbnailData) then
        payloads["thumbnail.png"] = thumbnailData
      elseif not thumbnailOk then
        diagnosticsModule.write(runtime.diagnostics, "W", "package_thumbnail_omitted", thumbnailData, true)
      end
    end
    local manifestFiles = {}
    local packageNames = {"vehicle.vdna.json", "compatibility.json"}
    if payloads["thumbnail.png"] then packageNames[#packageNames + 1] = "thumbnail.png" end
    packageNames[#packageNames + 1] = "README.txt"
    for _, name in ipairs(packageNames) do
      local digest = packageSHA(payloads[name])
      if not digest then setResult(false, "checksum_unavailable", "SHA-256 is required for Vehicle DNA packages"); publishState(); return false end
      manifestFiles[#manifestFiles + 1] = {name = name, bytes = #payloads[name], sha256 = digest}
    end
    local manifest = {
      format = "SoturineVehicleDNAPackage", packageVersion = vehicleDNAPackage.PACKAGE_VERSION,
      schemaVersion = entry.schemaVersion, generatorVersion = entry.generatorVersion,
      originId = entry.id, files = manifestFiles,
    }
    local okManifest, manifestJSON = adapter.encodeJSON(manifest, true)
    if not okManifest then setResult(false, manifestJSON.code, manifestJSON.message); publishState(); return false end
    payloads["manifest.json"] = manifestJSON
    local packageData, packageError = vehicleDNAPackage.build(payloads)
    if not packageData then setResult(false, packageError, "Vehicle DNA package validation failed before write"); publishState(); return false end
    local writeOk, writeResult = adapter.exportDNAPackage(packageData)
    if not writeOk then setResult(false, writeResult.code, writeResult.message); publishState(); return false end
    local digest = packageSHA(packageData)
    runtime.performance.exportMs = math.max(0, (adapter.clock() - started) * 1000)
    runtime.dna.sharePreview = {
      id = id, format = ".vdna.zip", bytes = #packageData, sha256 = digest,
      entries = #packageNames + 1, dependencies = util.deepCopy(entry.dependencies or {}),
      thumbnailIncluded = payloads["thumbnail.png"] ~= nil,
      privacy = payloads["thumbnail.png"] and "Metadata plus the explicitly captured managed vehicle image; no mod assets or scripts."
        or "Metadata only; no mod assets, scripts, absolute paths, or personal data.",
    }
    setResult(true, "vdna_package_exported", "Vehicle DNA package exported to the controlled share folder", {
      file = writeResult, bytes = #packageData, sha256 = digest, entries = #packageNames + 1,
    })
    publishState()
    return true
  end

  function C.importVehicleDNAPackage(reference)
    initialize()
    if runtime.state.busy then return false end
    if reference ~= nil and reference ~= "" and reference ~= "inbox" then
      setResult(false, "vdna_package_reference_invalid", "Only the fixed Vehicle DNA inbox is accepted"); publishState(); return false
    end
    local started = adapter.clock()
    local readOk, packageData = adapter.importDNAPackage()
    if not readOk then setResult(false, packageData.code, packageData.message); publishState(); return false end
    local inspected, inspectError = vehicleDNAPackage.inspect(packageData)
    if not inspected then setResult(false, inspectError, "Vehicle DNA package was rejected"); publishState(); return false end
    local manifestOk, manifest = adapter.decodeJSON(inspected.entries["manifest.json"])
    if not manifestOk then setResult(false, manifest.code, manifest.message); publishState(); return false end
    local validManifest, manifestError = vehicleDNAPackage.validateManifest(manifest, inspected, packageSHA)
    if not validManifest then setResult(false, manifestError, "Vehicle DNA package manifest was rejected"); publishState(); return false end
    local vehicleOk, envelope = adapter.decodeJSON(inspected.entries["vehicle.vdna.json"])
    if not vehicleOk or envelope.format ~= "SoturineVehicleDNAShare" or tonumber(envelope.shareVersion) ~= 1 then
      setResult(false, "vdna_package_vehicle_invalid", "Vehicle DNA package payload was rejected"); publishState(); return false
    end
    local compatibilityOk, compatibilityPreview = adapter.decodeJSON(inspected.entries["compatibility.json"] or "")
    if not compatibilityOk then
      setResult(false, "vdna_package_compatibility_invalid", "Vehicle DNA compatibility preview was rejected"); publishState(); return false
    end
    local entry, importError = vehicleDNAImport.sanitize(envelope.vehicleDNA)
    if not entry then setResult(false, importError, "Packaged Vehicle DNA failed schema validation"); publishState(); return false end
    if tonumber(manifest.schemaVersion) ~= tonumber(entry.schemaVersion)
      or tostring(manifest.generatorVersion or "") ~= tostring(entry.generatorVersion or "")
    then setResult(false, "vdna_package_schema_mismatch", "Package manifest schema does not match Vehicle DNA payload"); publishState(); return false end
    local originId = entry.id
    local exporterCompatibility = {
      status = type(compatibilityPreview.status) == "string" and compatibilityPreview.status:sub(1, 64) or "not_evaluated",
      registryStatus = type(compatibilityPreview.registryStatus) == "string" and compatibilityPreview.registryStatus:sub(1, 64) or nil,
      missing = math.max(0, math.floor(tonumber(compatibilityPreview.missing) or 0)),
      changed = math.max(0, math.floor(tonumber(compatibilityPreview.changed) or 0)),
    }
    local localCompatibility, localError = C.localImportCompatibility(entry)
    if not localCompatibility then
      setResult(false, localError.code or "local_compatibility_unavailable", localError.message or "Local compatibility could not be evaluated")
      publishState()
      return false
    end
    entry.extensions = util.shallowMerge(entry.extensions or {}, {
      exporterCompatibility = exporterCompatibility,
    })
    entry.lineage = util.shallowMerge(entry.lineage or {}, {
      originId = originId, importedAt = os.time(), importStrategy = "validated_vdna_package",
    })
    local validEntry, entryError = vehicleDNASchema.validateEntry(entry)
    if not validEntry then setResult(false, entryError, "Imported lineage metadata is invalid"); publishState(); return false end
    local thumbnailData, thumbnailDimensions = inspected.entries["thumbnail.png"], nil
    if thumbnailData then
      thumbnailDimensions = vehicleDNAGallery.pngDimensions(thumbnailData)
      if not thumbnailDimensions then setResult(false, "thumbnail_png_invalid", "Packaged thumbnail was rejected"); publishState(); return false end
    end
    runtime.dna.importPreview = {
      entry = entry,
      thumbnailData = thumbnailData,
      thumbnailDimensions = thumbnailDimensions,
      public = {
        originId = originId, summary = vehicleDNAStorage.summary(entry),
        dependencies = util.deepCopy(entry.dependencies or {}), packageBytes = #packageData,
        packageSha256 = packageSHA(packageData), thumbnailPresent = inspected.entries["thumbnail.png"] ~= nil,
        exporterCompatibility = exporterCompatibility,
        localCompatibility = util.deepCopy(localCompatibility),
        compatibility = util.deepCopy(localCompatibility),
      },
    }
    runtime.performance.importMs = math.max(0, (adapter.clock() - started) * 1000)
    setResult(true, "vdna_package_preview_ready", "Vehicle DNA package is valid; confirm import after reviewing dependencies", runtime.dna.importPreview.public)
    publishState()
    return true
  end

  function C.confirmVehicleDNAPackageImport()
    initialize()
    if runtime.state.busy or not runtime.dna.importPreview then return false end
    local updated, addError, id = vehicleDNAStorage.add(runtime.dna.library, runtime.dna.importPreview.entry)
    if not updated then setResult(false, addError, "Vehicle DNA package could not be stored"); publishState(); return false end
    local wroteThumbnail = false
    if runtime.dna.importPreview.thumbnailData then
      local writeOk, writeError = adapter.writeDNAThumbnail(id, runtime.dna.importPreview.thumbnailData)
      if not writeOk then setResult(false, writeError.code, writeError.message); publishState(); return false end
      wroteThumbnail = true
      local metadata = vehicleDNAGallery.managedMetadata(id, runtime.dna.importPreview.thumbnailDimensions)
      updated, addError = vehicleDNAStorage.setThumbnail(updated, id, metadata)
      if not updated then adapter.removeDNAThumbnail(id); setResult(false, addError, "Imported thumbnail metadata failed validation"); publishState(); return false end
    end
    runtime.dna.selectedId = id
    runtime.dna.importPreview = nil
    local persisted = persistDNALibrary(updated, "vdna_package_imported", "Vehicle DNA package imported with a unique local ID")
    if not persisted and wroteThumbnail then adapter.removeDNAThumbnail(id) end
    return persisted
  end

  local function currentThumbnailState(entry)
    local okCapture, capture = adapter.captureCurrentState("thumbnail_preflight", entry.generation and entry.generation.seed)
    if not okCapture then return nil, capture end
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(capture.vehicleId)
    if not okSnapshot then return nil, snapshot end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then return nil, adapter.errorValue(scanError, "Thumbnail state scan failed") end
    local observed = {
      modelKey = capture.modelKey,
      configIdentity = configVerification.normalizePath(capture.selectedConfiguration),
      slots = vehicleDNANormalizer.normalizeSlots(scan),
      tuning = vehicleDNANormalizer.normalizeTuning(snapshot.variables, capture.tuning or snapshot.currentTuning),
      paints = vehicleDNANormalizer.normalizePaints(capture.paints or snapshot.paints),
    }
    local expected = {
      modelKey = entry.final.modelKey,
      configIdentity = configVerification.normalizePath(entry.final.configIdentity or (entry.base and entry.base.configPath)),
      slots = util.deepCopy(entry.final.slots or {}),
      tuning = util.deepCopy(entry.final.tuning or {}),
      paints = util.deepCopy(entry.final.paints or {}),
    }
    return {
      exact = util.deepEqual(expected, observed, 1e-8),
      fingerprint = vehicleDNAFingerprint.fingerprint(observed),
      observed = observed,
    }
  end

  function C.captureVehicleDNAThumbnail(id, options)
    initialize()
    if runtime.state.busy or runtime.dna.thumbnailPending then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    if not (entry.thumbnail and entry.thumbnail.kind == "managed") then
      local managedCount = 0
      for _, candidate in ipairs(runtime.dna.library.entries or {}) do
        if candidate.thumbnail and candidate.thumbnail.kind == "managed" then managedCount = managedCount + 1 end
      end
      if managedCount >= vehicleDNAGallery.MAX_MANAGED_THUMBNAILS then
        setResult(false, "thumbnail_count_limit", "Managed thumbnail limit reached"); publishState(); return false
      end
    end
    options = type(options) == "table" and options or {}
    local stateMatch, stateError = currentThumbnailState(entry)
    if not stateMatch then
      setResult(false, stateError.code or "thumbnail_state_unavailable", stateError.message or "Current vehicle state could not be verified"); publishState(); return false
    end
    if not stateMatch.exact and options.allowNonExact ~= true then
      setResult(false, "thumbnail_state_mismatch", "Restore the exact Vehicle DNA state or explicitly allow a non-exact thumbnail"); publishState(); return false
    end
    local started = adapter.clock()
    runtime.dna.thumbnailPending = id
    local captureOk, captureResult = adapter.captureDNAThumbnail(id, function(success, result)
      runtime.dna.thumbnailPending = nil
      runtime.performance.thumbnailLoadMs = math.max(0, (adapter.clock() - started) * 1000)
      if not success or runtime.state.busy then
        adapter.removeDNAThumbnail(id)
        setResult(false, success and "thumbnail_operation_conflict" or result.code, success and "Thumbnail capture overlapped another operation" or result.message)
        publishState(); return
      end
      local dimensions, reason = vehicleDNAGallery.pngDimensions(result.data)
      if not dimensions then adapter.removeDNAThumbnail(id); setResult(false, reason, "Captured thumbnail was rejected"); publishState(); return end
      local finalMatch, finalMatchError = currentThumbnailState(entry)
      if not finalMatch or (stateMatch.exact and not finalMatch.exact) then
        adapter.removeDNAThumbnail(id)
        setResult(false, "thumbnail_state_changed", finalMatchError and finalMatchError.message or "Vehicle state changed during thumbnail capture")
        publishState(); return
      end
      local metadata = vehicleDNAGallery.managedMetadata(id, dimensions, {
        exactState = stateMatch.exact,
        capturedFingerprint = finalMatch.fingerprint,
      })
      local updated, updateError = vehicleDNAStorage.setThumbnail(runtime.dna.library, id, metadata)
      if not updated then adapter.removeDNAThumbnail(id); setResult(false, updateError, "Thumbnail metadata could not be stored"); publishState(); return end
      persistDNALibrary(updated, "thumbnail_captured", "Vehicle DNA thumbnail captured")
    end)
    if not captureOk then runtime.dna.thumbnailPending = nil; setResult(false, captureResult.code, captureResult.message); publishState(); return false end
    setResult(true, "thumbnail_capture_started", "Capturing a bounded Vehicle DNA thumbnail", captureResult)
    publishState()
    return true
  end

  function C.removeVehicleDNAThumbnail(id)
    initialize()
    if runtime.state.busy then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    if entry.thumbnail and entry.thumbnail.kind == "managed" then
      local removeOk, removeError = adapter.removeDNAThumbnail(id)
      if not removeOk then setResult(false, removeError.code, removeError.message); publishState(); return false end
    end
    local updated, updateError = vehicleDNAStorage.setThumbnail(runtime.dna.library, id, nil)
    if not updated then setResult(false, updateError, "Thumbnail metadata could not be removed"); publishState(); return false end
    return persistDNALibrary(updated, "thumbnail_removed", "Vehicle DNA thumbnail removed; safe fallback restored")
  end

  function C.dnaEnvironment(entry)
    if not runtime.index.valid then
      local ok, err = rebuildIndex()
      if not ok then return nil, err end
    end
    local okModel, currentModel = adapter.getCurrentModelKey()
    if not okModel then return nil, currentModel end
    local snapshot = {variables = {}, paints = {}}
    local scan
    local currentConfigPath
    local okConfig, currentConfig = adapter.getCurrentConfig()
    if okConfig and type(currentConfig) == "table" then
      currentConfigPath = configVerification.normalizePath(
        currentConfig.partConfigFilename or currentConfig.configPath or currentConfig.configKey
      )
    end
    if currentModel == (entry.base and entry.base.modelKey) then
      local okSnapshot, snapshotOrError = adapter.getCurrentSlotSnapshot()
      if not okSnapshot then return nil, snapshotOrError end
      snapshot = snapshotOrError
      local scanError
      scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
      if not scan then return nil, adapter.errorValue(scanError, "Compatibility slot scan failed") end
    end
    local availableModIDs = {}
    for _, model in ipairs(runtime.index.models or {}) do
      local raw = model.raw or {}
      local id = raw.modID or raw.modId
      if id ~= nil then availableModIDs[tostring(id)] = true end
    end
    for _, config in ipairs(runtime.index.allConfigs or {}) do
      local raw = config.raw or {}
      local id = raw.modID or raw.modId
      if id ~= nil then availableModIDs[tostring(id)] = true end
    end
    for _, slot in ipairs(scan and scan.slots or {}) do
      for candidate, metadata in pairs(slot.candidateMetadata or {}) do
        if type(metadata) == "table" and metadata.sourceKind == "mod" then
          availableModIDs[tostring(metadata.modID or candidate)] = true
        end
      end
    end
    return {
      modelsByKey = runtime.index.modelsByKey,
      configs = runtime.index.allConfigs,
      scan = scan,
      variables = snapshot.variables or {},
      paints = snapshot.paints or {},
      gameVersion = adapter.getGameVersion(),
      extensionVersion = extensionVersion,
      targetBeamNG = runtime.compatibility.primaryTarget or "unknown",
      generatorVersion = vehicleDNASchema.GENERATOR_VERSION,
      currentModelKey = currentModel,
      currentConfigPath = currentConfigPath,
      availableModIDs = availableModIDs,
    }
  end

  function C.preflightVehicleDNA(id, mode)
    initialize()
    if runtime.state.busy then return false end
    local started = adapter.clock()
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local environment, environmentError = C.dnaEnvironment(entry)
    if not environment then setResult(false, environmentError.code, environmentError.message); publishState(); return false end
    local report = vehicleDNACompatibility.evaluate(entry, environment, mode)
    runtime.performance.compatibilityMs = math.max(0, (adapter.clock() - started) * 1000)
    runtime.dna.preflight = report
    runtime.dna.selectedId = id
    local reasonCode = report.status == "target_inspection_required" and "dna_target_inspection_required"
      or report.registryStatus == "registry_incompatible" and "dna_registry_preflight_incompatible"
      or report.registryStatus == "registry_compatible" and "dna_registry_preflight_compatible"
      or "dna_registry_preflight_exact"
    setResult(report.status ~= "incompatible", reasonCode, "Vehicle DNA registry preflight: " .. report.status, report)
    diagnosticsModule.write(runtime.diagnostics, "I", "dna_registry_preflight", report, true)
    publishState()
    return report.status ~= "incompatible", report
  end

  function C.pureSeedReplayVehicleDNA(id)
    initialize()
    if runtime.state.busy then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    if tonumber(entry.generation and entry.generation.generatorVersion) ~= vehicleDNASchema.GENERATOR_VERSION then
      setResult(false, "dna_replay_generator_unsupported", "This Vehicle DNA generator version is not supported for Pure Seed Replay")
      publishState()
      return false
    end
    local operation = entry.generation and entry.generation.operation
    if operation ~= "randomConfig" and operation ~= "scramble" and operation ~= "fullRandom" then
      setResult(false, "dna_replay_operation_unsupported", "This Vehicle DNA operation cannot be replayed")
      publishState()
      return false
    end
    local replaySettings = settingsModule.validate(entry.generation.settings or {})
    replaySettings.manualSeed = entry.generation.seed
    runtime.dna.selectedId = id
    local started = runAction(operation, replaySettings)
    if started and runtime.active then
      runtime.active.replayDNAId = id
      if entry.environment and entry.environment.beamNGVersion ~= adapter.getGameVersion() then
        runtime.active.warnings[#runtime.active.warnings + 1] = "Replay Seed is running in a different BeamNG environment and does not promise snapshot equality."
      end
    end
    return started
  end

  return C
end

return M
