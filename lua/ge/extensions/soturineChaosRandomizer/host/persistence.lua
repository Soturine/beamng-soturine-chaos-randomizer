-- Files owned by the mod: settings, DNA library, lineups, thumbnails and the migration report.

local core = require("ge/extensions/soturineChaosRandomizer/host/core")
local reader = require("ge/extensions/soturineChaosRandomizer/host/vehicleReader")
local transactionalJSON = require("ge/extensions/soturineChaosRandomizer/transactionalJSON")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local SETTINGS_PATH = "/settings/soturineChaosRandomizer/settings.json"
local SETTINGS_BACKUP_PATH = "/settings/soturineChaosRandomizer/settings.last-known-good.json"
local DEFAULTS_PATH = "/settings/soturineChaosRandomizer/defaults.json"
local DNA_LIBRARY_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/library.json"
local DNA_BACKUP_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/library.last-known-good.json"
local DNA_EXPORT_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/share/export.vdna.json"
local DNA_PACKAGE_EXPORT_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/share/export.vdna.zip"
local DNA_PACKAGE_INBOX_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/inbox/import.vdna.zip"
local DNA_THUMBNAIL_DIRECTORY = "/settings/soturineChaosRandomizer/vehicleDNA/thumbnails/"
local LINEUP_LIBRARY_PATH = "/settings/soturineChaosRandomizer/lineups/library.json"
local LINEUP_BACKUP_PATH = "/settings/soturineChaosRandomizer/lineups/library.last-known-good.json"
local LINEUP_EXPORT_PATH = "/settings/soturineChaosRandomizer/lineups/export.lineup.json"
local LINEUP_IMPORT_PATH = "/settings/soturineChaosRandomizer/lineups/inbox.lineup.json"
local MIGRATION_REPORT_PATH = "/settings/soturineChaosRandomizer/migration-report.json"
local MIGRATION_REPORT_BACKUP_PATH = "/settings/soturineChaosRandomizer/migration-report.last-known-good.json"
local OBSOLETE_REGISTRY_CACHE_PATH = "/settings/soturineChaosRandomizer/cache/catalog-v1.json"

-- Files that this session wrote and read back: known to be good without reading them.
local checkedFiles = {}

local function moveFile(from, to)
  local ok, result = pcall(function() return FS:renameFile(from, to) end)
  return ok and result == 0
end

local function transactionalStore(path, backupPath, value, previous, failureCode)
  if type(jsonReadFile) ~= "function" or type(jsonWriteFile) ~= "function" then
    return false, core.errorValue(failureCode, "Transactional JSON persistence is unavailable")
  end
  local ok, result = transactionalJSON.store({
    path = path, backupPath = backupPath, value = value, previous = previous,
    move = checkedFiles[path] and moveFile or nil,
    read = function(readPath)
      local worked, readValue = pcall(jsonReadFile, readPath)
      return worked, worked and readValue or nil
    end,
    write = function(writePath, writeValue)
      -- Not indented: the game writes that nine times faster.
      local worked, written = pcall(jsonWriteFile, writePath, writeValue, false, nil, true)
      return worked and written ~= false
    end,
  })
  checkedFiles[path] = ok or nil
  if ok then return true, result end
  return false, core.errorValue(failureCode, "Transactional JSON write failed", result)
end

local function loadSettings()
  if type(jsonReadFile) ~= "function" then return false, core.errorValue("unsupported_api", "JSON settings are unavailable") end
  local ok, value, source = core.safeCall("jsonReadFile settings", function()
    local user = jsonReadFile(SETTINGS_PATH)
    if type(user) == "table" then return user, "user" end
    local backup = jsonReadFile(SETTINGS_BACKUP_PATH)
    if type(backup) == "table" then return backup, "last_known_good" end
    local defaults = jsonReadFile(DEFAULTS_PATH)
    return defaults, "defaults"
  end)
  if not ok then return false, value end
  if type(value) ~= "table" then return false, core.errorValue("invalid_settings", "Settings are missing or malformed") end
  return true, util.deepCopy(value), source
end

local function saveSettings(settings)
  return transactionalStore(SETTINGS_PATH, SETTINGS_BACKUP_PATH, settings, nil, "settings_write_failed")
end

local function loadDNALibrary()
  if type(jsonReadFile) ~= "function" then
    return false, core.errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  local ok, result = core.safeCall("jsonReadFile Vehicle DNA library", function()
    local primary = jsonReadFile(DNA_LIBRARY_PATH)
    if type(primary) == "table" then return {value = primary, source = "primary"} end
    local backup = jsonReadFile(DNA_BACKUP_PATH)
    if type(backup) == "table" then return {value = backup, source = "last_known_good"} end
    return {value = nil, source = "missing"}
  end)
  if not ok then return false, result end
  return true, util.deepCopy(result.value), result.source
end

local function loadDNALibraryBackup()
  if type(jsonReadFile) ~= "function" then
    return false, core.errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  local ok, result = core.safeCall("jsonReadFile Vehicle DNA last-known-good", function()
    return jsonReadFile(DNA_BACKUP_PATH)
  end)
  if not ok then return false, result end
  return true, type(result) == "table" and util.deepCopy(result) or nil
end

-- A copy of a library that could not be read in full, under a name that no save uses.
local function preserveDNALibrary(library)
  if type(jsonWriteFile) ~= "function" then
    return false, core.errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  -- One copy per revision: opening the game again does not pile up equal files.
  local revision = math.max(0, math.floor(tonumber(type(library) == "table" and library.revision) or 0))
  local path = DNA_LIBRARY_PATH:gsub("%.json$", string.format(".unreadable-%.0f.json", revision))
  local ok, written = pcall(jsonWriteFile, path, util.deepCopy(library), true, nil, true)
  if not ok or written == false then return false, core.errorValue("dna_storage_preserve_failed", "The Vehicle DNA library copy failed") end
  return true, {path = path}
end

local function saveDNALibrary(library, lastKnownGood)
  if type(jsonReadFile) ~= "function" or type(jsonWriteFile) ~= "function" then
    return false, core.errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  if type(library) ~= "table" then return false, core.errorValue("dna_library_invalid", "Vehicle DNA library data is invalid") end
  local function write(path, value)
    local ok, result = pcall(jsonWriteFile, path, value, false, nil, true)
    return ok and result ~= false
  end
  local function read(path)
    local ok, result = pcall(jsonReadFile, path)
    return ok and result or nil
  end
  local function recover(cause)
    if type(lastKnownGood) ~= "table" or not write(DNA_LIBRARY_PATH, lastKnownGood) then
      return false, core.errorValue("dna_storage_recovery_failed", "Vehicle DNA storage failed and last-known-good could not be restored", {cause = cause})
    end
    local recovered = read(DNA_LIBRARY_PATH)
    if type(recovered) ~= "table" or not util.deepEqual(recovered, lastKnownGood, util.FILE_PRECISION) then
      return false, core.errorValue("dna_storage_recovery_failed", "Vehicle DNA last-known-good read-back failed", {cause = cause})
    end
    return false, core.errorValue("dna_storage_recovered", "Vehicle DNA write failed; last-known-good was restored", {
      cause = cause, recovered = true, revision = recovered.revision,
    })
  end
  local function stored()
    local readback = read(DNA_LIBRARY_PATH)
    return type(readback) == "table" and util.deepEqual(readback, library, util.FILE_PRECISION)
  end
  local success = {path = DNA_LIBRARY_PATH, backupPath = DNA_BACKUP_PATH, verified = true}
  -- See transactionalJSON: a file checked in this session becomes the backup as it is.
  if checkedFiles[DNA_LIBRARY_PATH] and moveFile(DNA_LIBRARY_PATH, DNA_BACKUP_PATH) then
    if write(DNA_LIBRARY_PATH, library) and stored() then return true, success end
    checkedFiles[DNA_LIBRARY_PATH] = nil
    if moveFile(DNA_BACKUP_PATH, DNA_LIBRARY_PATH) then
      return false, core.errorValue("dna_storage_recovered", "Vehicle DNA write failed; last-known-good was restored", {
        cause = "dna_storage_primary_write_failed", recovered = true,
      })
    end
    return recover("dna_storage_primary_write_failed")
  end
  if type(lastKnownGood) == "table" and not write(DNA_BACKUP_PATH, lastKnownGood) then
    local primary = read(DNA_LIBRARY_PATH)
    if type(primary) == "table" and util.deepEqual(primary, lastKnownGood, util.FILE_PRECISION) then
      return false, core.errorValue("dna_storage_recovered", "Vehicle DNA backup write failed; primary remained at last-known-good", {
        cause = "dna_storage_backup_write_failed", recovered = true, revision = primary.revision,
      })
    end
    return recover("dna_storage_backup_write_failed")
  end
  if not write(DNA_LIBRARY_PATH, library) then return recover("dna_storage_primary_write_failed") end
  if not stored() then return recover("dna_storage_primary_readback_failed") end
  checkedFiles[DNA_LIBRARY_PATH] = true
  return true, success
end

local function loadLineupLibrary()
  if type(jsonReadFile) ~= "function" then return false, core.errorValue("lineup_storage_unavailable", "Lineup JSON storage is unavailable") end
  local ok, value, source = core.safeCall("jsonReadFile lineup library", function()
    local primary = jsonReadFile(LINEUP_LIBRARY_PATH)
    if type(primary) == "table" then return primary, "primary" end
    local backup = jsonReadFile(LINEUP_BACKUP_PATH)
    if type(backup) == "table" then return backup, "last_known_good" end
    return nil, "missing"
  end)
  if not ok then return false, value end
  return true, type(value) == "table" and util.deepCopy(value) or nil, source
end

local function saveLineupLibrary(library)
  return transactionalStore(LINEUP_LIBRARY_PATH, LINEUP_BACKUP_PATH, library, nil, "lineup_write_failed")
end

local function writeMigrationReport(report)
  return transactionalStore(
    MIGRATION_REPORT_PATH, MIGRATION_REPORT_BACKUP_PATH, report, nil, "migration_report_write_failed"
  )
end

local function exportLineup(lineup)
  if type(jsonWriteFile) ~= "function" then return false, core.errorValue("lineup_export_unavailable", "Lineup export is unavailable") end
  local ok, value = core.safeCall("jsonWriteFile lineup export", function() return jsonWriteFile(LINEUP_EXPORT_PATH, util.deepCopy(lineup), true, nil, true) end)
  return ok and value ~= false, ok and {path = LINEUP_EXPORT_PATH} or value
end

local function importLineup()
  if type(jsonReadFile) ~= "function" then return false, core.errorValue("lineup_import_unavailable", "Lineup import is unavailable") end
  local ok, value = core.safeCall("jsonReadFile lineup inbox", function() return jsonReadFile(LINEUP_IMPORT_PATH) end)
  if not ok then return false, value end
  if type(value) ~= "table" then return false, core.errorValue("lineup_import_missing", "The fixed lineup inbox file was not found") end
  return true, util.deepCopy(value)
end

local function userRealPath(virtualPath, directory)
  if FS == nil or type(virtualPath) ~= "string" or virtualPath:find("..", 1, true)
    or not virtualPath:match("^/settings/soturineChaosRandomizer/vehicleDNA/")
  then return nil, core.errorValue("controlled_path_invalid", "The controlled Vehicle DNA path is invalid") end
  local ok, result = core.safeCall("FS:getUserPath", function()
    local root = FS:getUserPath()
    if type(root) ~= "string" or root == "" then return nil end
    if directory and type(FS.directoryCreate) == "function" then FS:directoryCreate(directory, true) end
    local separator = package.config and package.config:sub(1, 1) or "/"
    local relative = virtualPath:gsub("^/", ""):gsub("/", separator)
    if root:sub(-1) ~= "/" and root:sub(-1) ~= "\\" then root = root .. separator end
    return root .. relative
  end)
  if not ok or type(result) ~= "string" then return nil, result end
  return result
end

local function writeControlledBinary(virtualPath, directory, data)
  if type(io) ~= "table" or type(io.open) ~= "function" or type(data) ~= "string" then
    return false, core.errorValue("binary_write_unavailable", "Controlled binary writing is unavailable")
  end
  local realPath, pathError = userRealPath(virtualPath, directory)
  if not realPath then return false, pathError end
  local ok, result = core.safeCall("controlled binary write", function()
    local file = io.open(realPath, "wb")
    if not file then return false end
    local written = file:write(data)
    file:close()
    if not written then return false end
    local readback = io.open(realPath, "rb")
    if not readback then return false end
    local observed = readback:read("*all")
    readback:close()
    return observed == data
  end)
  if not ok or result ~= true then return false, core.errorValue("binary_write_failed", "Controlled binary write/read-back failed") end
  return true, {path = virtualPath, bytes = #data}
end

local function readControlledBinary(virtualPath, maximum)
  if type(io) ~= "table" or type(io.open) ~= "function" then
    return false, core.errorValue("binary_read_unavailable", "Controlled binary reading is unavailable")
  end
  local realPath, pathError = userRealPath(virtualPath)
  if not realPath then return false, pathError end
  local ok, result = core.safeCall("controlled binary read", function()
    local file = io.open(realPath, "rb")
    if not file then return nil end
    local value = file:read((maximum or 524288) + 1)
    file:close()
    return value
  end)
  if not ok then return false, result end
  if type(result) ~= "string" then return false, core.errorValue("controlled_file_missing", "The controlled file does not exist") end
  if #result > (maximum or 524288) then return false, core.errorValue("controlled_file_size_limit", "The controlled file exceeds its size limit") end
  return true, result
end

local function exportDNAPackage(data)
  return writeControlledBinary(DNA_PACKAGE_EXPORT_PATH, "/settings/soturineChaosRandomizer/vehicleDNA/share/", data)
end

local function importDNAPackage()
  return readControlledBinary(DNA_PACKAGE_INBOX_PATH, 524288)
end

local function thumbnailPath(id)
  local safe = tostring(id or ""):gsub("[^A-Za-z0-9_-]", "-"):sub(1, 96)
  if safe == "" then return nil end
  return DNA_THUMBNAIL_DIRECTORY .. safe .. ".png"
end

local function readDNAThumbnail(id)
  local virtualPath = thumbnailPath(id)
  if not virtualPath then return false, core.errorValue("thumbnail_path_invalid", "Thumbnail ID is invalid") end
  return readControlledBinary(virtualPath, 262144)
end

local function writeDNAThumbnail(id, data)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or type(data) ~= "string" or #data > 262144 then
    return false, core.errorValue("thumbnail_write_invalid", "Thumbnail data is invalid")
  end
  return writeControlledBinary(virtualPath, DNA_THUMBNAIL_DIRECTORY, data)
end

local function captureDNAThumbnail(id, callback)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or type(callback) ~= "function" or type(extensions) ~= "table" or type(extensions.load) ~= "function" then
    return false, core.errorValue("thumbnail_capture_unavailable", "Thumbnail capture is unavailable")
  end
  pcall(extensions.load, "render_renderViews")
  pcall(extensions.load, "util_screenshotCreator")
  if type(render_renderViews) ~= "table" or type(render_renderViews.takeScreenshot) ~= "function"
    or type(util_screenshotCreator) ~= "table" or type(util_screenshotCreator.frameVehicle) ~= "function"
    or type(vec3) ~= "function" or type(quatFromDir) ~= "function"
  then return false, core.errorValue("thumbnail_capture_unavailable", "The inspected screenshot chain is unavailable") end
  local okVehicle, vehicleId = reader.getCurrentVehicleId()
  local vehicle = okVehicle and getObjectByID(vehicleId) or nil
  if not vehicle or type(vehicle.getSpawnWorldOOBB) ~= "function" then
    return false, core.errorValue("thumbnail_vehicle_unavailable", "No active vehicle is available for thumbnail capture")
  end
  local realPath, pathError = userRealPath(virtualPath, DNA_THUMBNAIL_DIRECTORY)
  if not realPath then return false, pathError end
  local ok, result = core.safeCall("bounded Vehicle DNA thumbnail capture", function()
    local box = vehicle:getSpawnWorldOOBB()
    local center = box:getCenter()
    local resolution, fov, nearPlane = vec3(500, 281, 0), 50, 0.1
    local position = util_screenshotCreator.frameVehicle(vehicle, fov, nearPlane, resolution.x / resolution.y)
    render_renderViews.takeScreenshot({
      pos = position,
      rot = quatFromDir(center - position),
      filename = realPath,
      renderViewName = "soturineVehicleDNAThumbnail",
      resolution = resolution,
      fov = fov,
      nearPlane = nearPlane,
      screenshotDelay = 0.5,
    }, function()
      local readOk, data = readControlledBinary(virtualPath, 262144)
      callback(readOk, readOk and {path = virtualPath, data = data, bytes = #data} or data)
    end)
    return true
  end)
  if not ok or result ~= true then return false, result end
  return true, {pending = true, path = virtualPath}
end

local function removeDNAThumbnail(id)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or FS == nil or type(FS.removeFile) ~= "function" then
    return false, core.errorValue("thumbnail_delete_unavailable", "Thumbnail deletion is unavailable")
  end
  local ok, result = core.safeCall("FS:removeFile Vehicle DNA thumbnail", function()
    if type(FS.fileExists) == "function" and not FS:fileExists(virtualPath) then return true end
    local removed = FS:removeFile(virtualPath)
    return removed == 0 or removed == true
  end)
  if not ok or result ~= true then return false, core.errorValue("thumbnail_delete_failed", "Managed thumbnail could not be removed") end
  return true, {path = virtualPath}
end

local function exportDNAFile(entry)
  if type(jsonWriteFile) ~= "function" then return false, core.errorValue("dna_export_unavailable", "Vehicle DNA file export is unavailable") end
  local ok, result = core.safeCall("jsonWriteFile Vehicle DNA export", function()
    return jsonWriteFile(DNA_EXPORT_PATH, util.deepCopy(entry), true, nil, true)
  end)
  if not ok then return false, result end
  if result == false then return false, core.errorValue("dna_export_failed", "Vehicle DNA file export failed") end
  return true, {path = DNA_EXPORT_PATH}
end

-- Versions up to 0.7.12 wrote a 13 MB catalogue here that was always above
-- the 4 MB read limit: it cost seconds per session and never hit once.
local function removeObsoleteRegistryCache()
  if FS == nil then return false end
  local ok, removed = pcall(function()
    if not FS:fileExists(OBSOLETE_REGISTRY_CACHE_PATH) then return false end
    FS:removeFile(OBSOLETE_REGISTRY_CACHE_PATH)
    return true
  end)
  return ok and removed == true
end

M.loadSettings = loadSettings
M.saveSettings = saveSettings
M.loadDNALibrary = loadDNALibrary
M.loadDNALibraryBackup = loadDNALibraryBackup
M.saveDNALibrary = saveDNALibrary
M.preserveDNALibrary = preserveDNALibrary
M.loadLineupLibrary = loadLineupLibrary
M.saveLineupLibrary = saveLineupLibrary
M.writeMigrationReport = writeMigrationReport
M.exportLineup = exportLineup
M.importLineup = importLineup
M.exportDNAFile = exportDNAFile
M.exportDNAPackage = exportDNAPackage
M.importDNAPackage = importDNAPackage
M.readDNAThumbnail = readDNAThumbnail
M.writeDNAThumbnail = writeDNAThumbnail
M.captureDNAThumbnail = captureDNAThumbnail
M.removeDNAThumbnail = removeDNAThumbnail
M.removeObsoleteRegistryCache = removeObsoleteRegistryCache
M.DNA_LIBRARY_PATH = DNA_LIBRARY_PATH
M.DNA_BACKUP_PATH = DNA_BACKUP_PATH
M.DNA_EXPORT_PATH = DNA_EXPORT_PATH
M.DNA_PACKAGE_EXPORT_PATH = DNA_PACKAGE_EXPORT_PATH
M.DNA_PACKAGE_INBOX_PATH = DNA_PACKAGE_INBOX_PATH
M.DNA_THUMBNAIL_DIRECTORY = DNA_THUMBNAIL_DIRECTORY
M.LINEUP_LIBRARY_PATH = LINEUP_LIBRARY_PATH
M.SETTINGS_BACKUP_PATH = SETTINGS_BACKUP_PATH
M.LINEUP_BACKUP_PATH = LINEUP_BACKUP_PATH
M.MIGRATION_REPORT_PATH = MIGRATION_REPORT_PATH
M.LINEUP_EXPORT_PATH = LINEUP_EXPORT_PATH
M.LINEUP_IMPORT_PATH = LINEUP_IMPORT_PATH

return M
