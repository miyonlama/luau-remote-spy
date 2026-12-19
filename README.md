# luau-remote-spy

Client-side Luau remote spy with an on-screen UI: logs RemoteEvent and RemoteFunction traffic for script development.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/remote_spy.luau"))()
```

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
- `__newindex` is not hooked, so incoming `OnClientInvoke` callbacks are not logged.
- Requires a client executor exposing `hookmetamethod`, `getnamecallmethod`, and `getgenv`.
- Inject once per session; re-running stacks hooks.
- Incoming `OnClientEvent` connections made before injection are not captured.
