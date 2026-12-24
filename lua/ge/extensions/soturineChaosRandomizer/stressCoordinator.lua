-- Developer stress run: repeats operations with fixed settings and reports the totals.

local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local rngModule = require("ge/extensions/soturineChaosRandomizer/rng")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local stressRunner = require("ge/extensions/soturineChaosRandomizer/stressRunner")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local publishState = ctx.publishState
  local initialize = ctx.initialize
  local runActionInternal = ctx.runActionInternal
  local applySettingsSnapshot = ctx.applySettingsSnapshot

  function C.restoreStressSettings()
    if runtime.stress and runtime.stress.originalSettings then
      runtime.settings = settingsModule.validate(runtime.stress.originalSettings)
      historyModule.setLimit(runtime.history, runtime.settings.historyLimit)
      diagnosticsModule.setEnabled(runtime.diagnostics, runtime.settings.diagnosticLogging)
      adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
      runtime.stress.originalSettings = nil
    end
  end

  function C.cancelDeveloperStressInternal(reason)
    if not runtime.stress or not runtime.stress.active then return false end
    stressRunner.cancel(runtime.stress, reason)
    if runtime.active and runtime.active.stressIteration then
      services.operation.cancelOperation("stress_cancelled", "Developer stress diagnostics were cancelled")
    else
      C.restoreStressSettings()
      publishState()
    end
    return true
  end

  function C.runDeveloperStress(options)
    initialize()
    if runtime.state.busy or (runtime.stress and runtime.stress.active) then
      services.operation.setResult(false, "busy", "Another operation is already running")
      publishState()
      return false
    end
    if not runtime.capabilities.developerStress then
      services.operation.setResult(false, "stress_unsupported", "No supported operation is available for developer stress diagnostics")
      publishState()
      return false
    end
    local state, createError = stressRunner.create(options, adapter.clock())
    if not state then
      services.operation.setResult(false, createError, "Developer stress options exceed the safe limits")
      publishState()
      return false
    end
    local okVehicle, vehicleId = adapter.getCurrentVehicleId()
    if not okVehicle or vehicleId == nil then
      services.operation.setResult(false, "no_active_vehicle", "Spawn or enter a vehicle before starting developer stress diagnostics")
      publishState()
      return false
    end
    state.generator = rngModule.new(state.options.seed)
    state.vehicleId = vehicleId
    state.originalSettings = util.deepCopy(runtime.settings)
    runtime.stress = state
    diagnosticsModule.setEnabled(runtime.diagnostics, true)
    diagnosticsModule.write(runtime.diagnostics, "I", "developer_stress_started", {
      iterations = state.options.iterations,
      mode = state.options.mode,
      maxDuration = state.options.maxDuration,
    }, true)
    publishState()
    return true
  end

  function C.cancelDeveloperStress()
    return C.cancelDeveloperStressInternal("manual")
  end

  function C.getDeveloperStressState()
    return services.publisher.publicStressState()
  end

  function C.startStressIteration()
    local stress = runtime.stress
    if not stress or not stress.active or not stress.pendingNext or runtime.state.busy then return end
    if adapter.clock() - stress.startedAt >= stress.options.maxDuration then
      stressRunner.cancel(stress, "duration_limit")
      publishState()
      return
    end
    stress.pendingNext = false
    stress.currentIteration = stress.currentIteration + 1
    local iteration = stress.currentIteration
    local action = stressRunner.operationFor(stress, iteration)
    if not runtime.capabilities[action] then
      action = runtime.capabilities.scramble and "scramble" or "randomConfig"
    end
    local seed = stressRunner.iterationSeed(stress, stress.generator, iteration)
    stress.currentSeed = seed
    local snapshot = util.deepCopy(runtime.settings)
    snapshot.manualSeed = seed
    applySettingsSnapshot(snapshot)
    local before = stress.summary.attempts
    local started = runActionInternal(action, {
      stressIteration = iteration,
      operationTimeout = stress.options.operationTimeout,
    })
    if not started and stress.summary.attempts == before then
      stressRunner.record(stress, {
        success = false,
        duration = 0,
        seed = seed,
        phase = "selection",
      })
      if not stress.active then C.restoreStressSettings() end
    end
    publishState()
  end

  return C
end

return M
