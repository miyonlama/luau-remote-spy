# luau-remote-spy

Client-side Luau remote spy: logs RemoteEvent and RemoteFunction traffic for script development.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/remote_spy.luau"))()
```

## Use

- Console output: `[RemoteSpy #id] Direction Path:Method(args)`.
- `getgenv().RemoteSpy.Logs` holds entries: `{ id, time, direction, method, remote, name, args, result }`.
- `getgenv().RemoteSpy.Dump(id)` prints one entry; `Clear()` empties the log.
- `Enabled`, `Verbose`, and `MaxLogs` toggle behavior.

## Notes

- Requires a client executor exposing `hookmetamethod`, `getnamecallmethod`, and `getgenv`.
- Inject once per session; re-running stacks hooks.
- Incoming `OnClientEvent` connections made before injection are not captured.
- Incoming `OnClientInvoke` capture depends on `__newindex` hook support.
