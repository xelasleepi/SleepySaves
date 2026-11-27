# Options

Pass options as a table: `loadstring(...)({ ... })`, or set `getgenv().SSI_OPTIONS` (or `_G.SSI_OPTIONS`) before running. Anything you leave out keeps its default. The defaults live in the `DEFAULTS` table at the top of `ssi.luau`.

## What to save

| Option | Default | Description |
|---|---|---|
| `Mode` | `"place"` | `"place"` saves the whole game as a place. `"objects"` saves only `Objects` as a model (`.rbxm`, or `.rbxmx` with XML). |
| `Objects` | `nil` | `{ Instance }` to save in objects mode. |
| `SavePlayerCharacters` | `false` | Keep other players' characters in Workspace. |
| `SaveLocalCharacter` | `false` | Keep your own character in Workspace. |
| `SaveLocalPlayer` | `true` | Copy your PlayerGui, PlayerScripts, Backpack and StarterGear into `SSI_Saved`. Their live state often differs from the Starter copies. |
| `SkipRobloxDefaults` | `true` | Leave out Roblox's own PlayerModule, chat scripts and default GUIs from the copies above. A same-named copy in StarterPlayerScripts / StarterGui means the game ships its own, and then it's kept. |
| `NilInstances` | `true` | Save instances parented to nil, plus scripts the game hid. See [hidden scripts](HOW-IT-WORKS.md#nil-instances-and-hidden-scripts). |
| `MaxNilInstances` | `50000` | Cap on the nil roots saved. |
| `SaveUnknownServices` | `true` | Children of services that aren't normal place services go into `SSI_Saved/Service_<name>`. |
| `IgnoreNotArchivable` | `false` | `true` skips instances with `Archivable = false`, which is what Studio's own save does. By default they're saved. |
| `IgnoreDefaultProperties` | `false` | `true` leaves out values equal to a fresh `Instance.new` of the class. That matters for XML size; with binary the saving is small. |
| `IgnoreList` | `{}` | Instances, class names or whole services to leave out, with their descendants. Example: `{ workspace.Map, "Sound", game.Lighting }`. |
| `IgnoreProperties` | `{}` | Properties never written: `"Transparency"` (every class) or `"Part.Color"` (one class). |
| `ExtraInstances` | `{}` | More instances to save in place mode, under `SSI_Saved/Extra`. Example: something in CoreGui or a nil instance you hold a reference to. |
| `Anonymous` | `false` | Replace your Name and DisplayName with `Player`, and your UserId with `1`, in saved strings and scripts. |

## Scripts

| Option | Default | Description |
|---|---|---|
| `Decompile` | `true` | Decompile LocalScripts, ModuleScripts and client-run Scripts. With `false`, scripts already in the decompile cache still get their source. |
| `DecompileTimeout` | `30` | Seconds per script before giving up. |
| `SaveBytecode` | `true` | Put the bytecode (base64) in a comment inside scripts that couldn't be decompiled, so you can decompile them later. |
| `DecompileIgnore` | `{}` | Instances or class names whose scripts aren't decompiled (they get a short comment instead). |
| `DecompileCache` | `true` | Keep decompiled scripts in `SSI/decompile-cache/<placeId>.json` and reuse them. The key is `getscripthash`, or md5 of the bytecode. |
| `DecompileThreads` | `1` | How many executor `decompile` calls may run at once. Only helps when your executor's `decompile` yields, for example when it calls a server. |
| `WebDecompile` | `false` | `true` (or `"fallback"`): scripts the executor can't decompile go to the web decompiler. That covers an error, a timeout, "failed" text, or empty output for real bytecode. `"prefer"`: every script goes to the web first, and the executor is the backup. **This sends the game's client bytecode to a third-party service.** |
| `WebDecompiler` | `"luacid"` | Which service. See below. |
| `WebDecompilerKey` | `nil` | API key for luacid.dev, for higher limits. |

### `WebDecompiler`

- **A preset name.** Currently only `"luacid"`: `POST https://api.luacid.dev/decompile` with a base64 body. The keyless tier allows 60 requests a minute, 2 at once, and 512 KB per script.
- **A table that tweaks the preset**, for example `{ Query = { indent = "2", type_annotations = "useful" } }`. Query keys are luacid's [decompile options](https://luacid.dev/docs/decompile).
- **A table with `Url`**, which describes another service. Fields:

  | Field | Default | Description |
  |---|---|---|
  | `Url` | required | The endpoint to POST to. |
  | `Base64` | `false` | Send the bytecode base64-encoded. |
  | `ContentType` | `text/plain` with base64, `application/octet-stream` without | The request's Content-Type. |
  | `Query` | none | Query-string parameters added to `Url`. |
  | `Key`, `KeyHeader`, `KeyPrefix` | none, `"Authorization"`, `"Bearer "` | An API key, and the header it's sent in. |
  | `PerMinute` | `30` | Requests per rolling minute. |
  | `InFlight` | `1` | Requests at the same time. |
  | `MaxBytes` | no limit | Bytecode larger than this isn't sent. |
  | `Timeout` | `60` | Seconds to wait for an answer. |
  | `Retries` | `3` | Extra attempts after a 429, a 5xx or no answer. |

  The service must answer 2xx with the source as the body. Errors in the form `{"error":{"code","message"}}` are shown in the script's comment.
- **A function** `function(bytecode, script) return source end`, to run any decompiler you like.

On every service, SSI:

- waits for `Retry-After` on a 429
- stops sending after a 401 or 403, or after 8 timeouts or server errors in a row
- treats an HTML page in place of source as a failure

## Hidden properties

| Option | Default | Description |
|---|---|---|
| `UseGetProperties` | `true` | Use `getproperties(instance)` bulk reads when the executor has it (Volt). |
| `UseSerializationService` | `true` | Use the engine serializer for properties scripts can't read. |
| `OracleClasses` | unions, MeshParts, Terrain, wraps, curves, AnimationClips, styles, Path2D, AnimationRigData, FaceControls, MaterialVariants, TerrainDetail, WeldConstraints, SurfaceAppearances, Humanoids, Decals, WrapTargets | Classes (and their subclasses) sent through the engine serializer. |
| `OracleBatch` | `64` | Instances per serializer call. |
| `TerrainVoxelFallback` | `true` | When SmoothGrid can't be read, read the voxels with `ReadVoxels` and save them, plus a module that rebuilds the terrain in Studio. |
| `TerrainBounds` | `nil` | `{ Min = Vector3, Max = Vector3 }` in studs for that voxel scan. The default is the bounds of loaded parts plus `TerrainScanPadding`. |
| `TerrainScanPadding` | `512` | Studs added around the parts' bounds. |
| `TerrainBudgetSeconds` | `180` | Time limit for the voxel scan. A partial scan is saved and marked as partial. |

## Streaming

These only matter when `Workspace.StreamingEnabled` is on.

| Option | Default | Description |
|---|---|---|
| `ForceStreaming` | `true` | Run the streaming pass: call `RequestStreamAroundAsync` on a grid of points, nearest first, over several passes. |
| `StreamBounds` | `nil` | `{ Min = Vector3, Max = Vector3 }` to cover. The default is the bounds of loaded parts, measured again on each pass, so the area grows as more of the map loads. |
| `StreamStep` | `300` | Grid spacing in studs. It grows automatically when the grid would need more than 4 × `MaxStreamRequests` points. |
| `StreamY` | `nil` | A fixed height for every point. |
| `StreamYLayers` | `nil` | Vertical layers. The default is 1 to 4, depending on the height of the map. |
| `StreamTimeout` | `5` | Seconds per request. |
| `MaxStreamPasses` | `6` | The pass stops early when a pass loads no new parts. |
| `MaxStreamRequests` | `400` | Total requests. |
| `StreamBudgetSeconds` | `240` | Total time. |
| `StreamSettleSeconds` | `3` | Wait after the last request. |
| `KeepStreamedOut` | `true` | Parts that stream out again during the pass are still saved where they were. |
| `TryRaiseStreamRadius` | `true` | Raise `StreamingTargetRadius` / `StreamingMinRadius` on the client. The server still decides what it sends. |
| `StreamRadiusTarget` | `4096` | The radius to ask for. |
| `MoveCharacterFallback` | `false` | Also teleport your character to each point. **The game can see this.** |
| `MoveDwell` | `1.5` | Seconds to wait at each point when moving. |

## Animations

| Option | Default | Description |
|---|---|---|
| `RecoverAnimations` | `true` | Load the KeyframeSequence behind every AnimationId found, with `KeyframeSequenceProvider`, and save it under `SSI_Saved/Animations`. |
| `MaxAnimations` | `400` | Cap on the animations loaded. |
| `AnimBudgetSeconds` | `120` | Time limit. |

## Output

| Option | Default | Description |
|---|---|---|
| `Format` | `"binary"` | `"binary"` (`.rbxl` / `.rbxm`) or `"xml"` (`.rbxlx` / `.rbxmx`). |
| `Compress` | `true` | LZ4-compress binary chunks. |
| `VerifyWrite` | `true` | Read the binary file back and check it. If the executor mangled it, delete it and write XML instead. |
| `Folder` | `"SSI"` | The output folder in the executor's workspace. |
| `FileName` | `nil` | The default is `<place name> [<placeId>] <date>`. |
| `FlushBytes` | `4 MB` | With `appendfile`, the file is written in pieces of this size. |
| `WriteReport` | `true` | Write `... report.json`. |
| `WriteAssetManifest` | `true` | Write `... assets.json`. |
| `NativeCopy` | `true` | Also run the executor's own `saveplace` into `... native.rbxl` (Volt only). It roughly doubles the time spent decompiling. |
| `ShowStatus` | `true` | Show the progress label. |
| `AntiIdle` | `true` | Prevent the 20-minute idle kick during long saves. |
| `SafeMode` | `false` | Kick yourself after the streaming pass. Everything already loaded stays in memory, nothing streams out, and the server can't react during the save. |
| `Callback` | `nil` | `function(result)`, called when the save is done. See below. |
| `ApiDumpURLs` | the Roblox-Client-Tracker Full-API-Dump, then API-Dump | Where the API dump comes from, in order. It's cached as `SSI/api-dump-<version>.json`. |

### Callback result

```lua
{
	path = "SSI/My Game [123] 2026-11-27 12-00-00.rbxl",
	format = "binary",   -- or "xml" (also when the binary write fell back to XML)
	bytes = 13249681,
	instances = 66082,
	properties = 1417415,
	scripts = { decompiled, web, failed, cached, fromDisk, server, ignored, empty },
	oracle = { instances, failed, batches },
	terrain = "smoothgrid" | "voxels" | "voxels (partial)" | "none",
	seconds = 10.6,
	data = nil,          -- the file contents, only when there's no appendfile (or in tests)
}
```

## Testing

| Option | Description |
|---|---|
| `Env` | A table whose functions replace executor globals (`writefile`, `decompile`, `request`, ...). `Env.capture = function(data, format)` takes the output instead of writing a file. A key set to `false` hides that function. |
| `TestExports` | Return the internal modules (`Binary`, `Oracle`, `Scripts`, `Web`, codecs) instead of saving. |
| `SkipLoadWait` | Don't wait (up to 30 s) for `game:IsLoaded()`. |
