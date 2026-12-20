# luau-remote-spy

Client-side Luau scripts with on-screen UIs.

## Files

- `remote_spy.luau` — logs RemoteEvent and RemoteFunction traffic.
- `auto_chest_collect.luau` — Bubble Gum Simulator auto chest collect (direct `CollectChestReward` per ready island, plus optional `AutoCollect` world-key sweep).
- `hub.luau` — single-panel hub: chest auto-collect in the **Chests** tab, remote spy and diagnostics in the **Debug** tab.

## Load hub

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/hub.luau"))()
```

Hub panels:

- **Chests**: Auto Collect, Pass Sweep, Teleport fallback toggles (OFF by default); live chest island list (found / ready) scanned from `Workspace.FloatingIslands`; footer shows islands, ready count, sends, pass status.
- **Settings memory**: toggles and Event speed save locally to `bgs_hub_config.json` through the executor's `writefile`/`readfile` (`isfile` checked when present); fresh device or missing/invalid file starts everything OFF and speed at 300. Saves on each toggle, flight start, and hub unload; without file APIs the hub runs in-memory only.
- **Event**: **Unlock All Islands** button flies the character from 1 m to 1684 m (Y 10 to 16841 studs; world Y is 10x the height counter) at 300 studs/s (~56 s) with noclip (character part `CanCollide` disabled during flight, originals restored on stop), keeping Humanoid in Jumping/Freefall state; starts at the `Workspace.FloatingIslands.Christmas World` column centre (falls back to current X/Z); progress bar and height readout in metres; click again to stop. Character reset or hub unload stops the flight and restores collisions. Speed is live-editable at `getgenv().BGSHub.Event.speed`.
- **Debug**: script version with hosted `hub-version` check; self-test (remotes present, spy hooks installed, chest islands found, `GetPlayerPasses` resolved; copies report); remote spy log with Spy ON/OFF, Copy, Clear; activity log with Copy.
- Window: draggable header, `-` minimize to floating draggable **HUB** button, `x` unloads UI and stops loops, `RightShift` toggles visibility.
- State exposed as `getgenv().BGSHub` (`Version`, `Spy`, `State`, `Event`, `Activity`, `Destroy`). Re-running destroys the old hub, reuses live spy hooks, and re-creates the UI.

## Load remote spy

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/remote_spy.luau"))()
```

## Load auto chest collect

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/auto_chest_collect.luau"))()
```

Auto chest collect panel: **Auto Collect** toggles `CollectChestReward` for each ready chest island found under `Workspace.FloatingIslands`; **Pass Sweep** also fires `AutoCollect` for every world key every 8 s. It teleports to a ready chest before retrying if the first call left the chest ready. State is exposed as `getgenv().AutoChestCollect`.

## UI

- **Spy: ON / OFF** toggles logging. OFF makes the hooks pass through immediately.
- The floating round **Hide / Show** icon toggles the panel's visibility and stays visible when the panel is hidden. It is draggable with mouse or touch: a tap toggles the panel, a drag moves the icon. Both the icon and the title bar are clamped to the screen.
- **Copy Logs** copies all current log lines with `setclipboard`.
- **Clear Logs** empties `RemoteSpy.Logs`.
- Log panel shows the newest 80 entries; title bar is draggable.
- Panel size scales with the viewport: width 45% (300–460 px), height 52% (210–320 px), centered on open.

## API

- `getgenv().RemoteSpy.Logs` holds entries: `{ id, time, direction, method, remote, name, args, result }`.
- `getgenv().RemoteSpy.Dump(id)` prints one entry.
- `getgenv().RemoteSpy.Export()` returns all entries as newline-joined text.
- `Enabled`, `Verbose`, `MaxLogs`, `UiMaxLines` are configurable.

## Performance and limits

- Console printing is off by default (`Verbose = false`); UI refresh runs every 0.35s.
- Log serialization is cached per entry; only visible entries are rendered during refresh.
- Outgoing logging hooks `__namecall` for `FireServer` only and tail-returns the original call; results are not captured. `InvokeServer` is not intercepted because wrapping its yield inside the hook froze the client.
- Hook logging runs inside `pcall` and skips the script's own calls with `checkcaller()`; the `__index` hook returns one cached `OnClientEvent` wrapper per remote.
- `Unhook()` restores the original `__namecall` and `__index` metamethods; the hub calls it on unload, and re-running `remote_spy.luau` unhooks the previous copy first.
- `__newindex` is not hooked, so incoming `OnClientInvoke` callbacks are not logged.
- Requires a client executor exposing `hookmetamethod`, `getnamecallmethod`, `getgenv`, and normally `checkcaller`.
- Incoming `OnClientEvent` connections made before injection are not captured.
