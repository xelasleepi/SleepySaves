# Options

Pass options as a table: `loadstring(...)({ ... })`, or set `getgenv().SLEEPYSAVES_OPTIONS` (or `_G.SLEEPYSAVES_OPTIONS`) before running. Anything you leave out keeps its default. The defaults live in the `DEFAULTS` table at the top of `sleepysaves.luau`.

Option names are case-insensitive (`decompile = false` works). A name Sleepy Saves doesn't know is reported in the console, so typos don't pass silently.

What to save can also go first, the way USSI and Synapse took it:

```lua
local ssi = loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"))
ssi({ ... })                        -- the whole game
ssi(game, { ... })                  -- the whole game
ssi(workspace.Map, { ... })         -- one instance, as a model
ssi({ workspace.A, workspace.B })   -- several instances, as one model
```

Each call runs one complete save, so the same `ssi` can be called again later. To keep the USSI snippet as it is, use [`saveinstance.luau`](#coming-from-universalsynsaveinstance).

## What to save

| Option | Default | Description |
|---|---|---|
| `Mode` | `"place"` | `"place"` saves the whole game as a place. `"objects"` saves only `Objects` as a model (`.rbxm`, or `.rbxmx` with XML). `"scripts"` is `"place"` with `ScriptsOnly`. USSI's `"full"` and `"optimized"` mean `"place"`, and `"invalidmode"` saves `ExtraInstances` as a model. |
| `Objects` | `nil` | `{ Instance }` to save in objects mode. |
| `ScriptsOnly` | `false` | Keep only scripts and the instances on the way to them. Branches without a script are dropped, and so are non-script children of scripts. The instances that are kept still have all their properties. Much faster and smaller when you only want the code. |
| `SavePlayerCharacters` | `false` | Keep other players' characters in Workspace. |
| `SaveLocalCharacter` | `false` | Keep your own character in Workspace. |
| `SaveLocalPlayer` | `true` | Copy your PlayerGui, PlayerScripts, Backpack and StarterGear into `SleepySaves`. Their live state often differs from the Starter copies. |
| `LocalPlayerToStarter` | `true` | What your PlayerGui and PlayerScripts have that StarterGui and StarterPlayerScripts don't (UI and scripts the game hands out at runtime) goes into StarterGui and StarterPlayerScripts in the file, so Studio shows the game's UI. Live copies of what those already have stay in `SleepySaves`. |
| `SaveOtherPlayers` | `true` | What other players carry that reaches your client: Backpack tools, `leaderstats` and the rest, under `SleepySaves.OtherPlayers.<name>`. Their tools are often the only copy of the game's weapons on the client. |
| `SkipRobloxDefaults` | `true` | Leave out Roblox's own PlayerModule, chat scripts and default GUIs from the copies above. A same-named copy in StarterPlayerScripts / StarterGui means the game ships its own, and then it's kept. |
| `NilInstances` | `true` | Save instances parented to nil, plus scripts the game hid. See [hidden scripts](HOW-IT-WORKS.md#nil-instances-and-hidden-scripts). |
| `MaxNilInstances` | `50000` | Cap on the nil roots saved. |
| `SaveUnknownServices` | `true` | Children of services that aren't normal place services go into `SleepySaves/Service_<name>`. |
| `IgnoreNotArchivable` | `false` | `true` skips instances with `Archivable = false`, which is what Studio's own save does. By default they're saved. |
| `IgnoreDefaultProperties` | `false` | `true` leaves out values equal to a fresh `Instance.new` of the class. That matters for XML size; with binary the saving is small. |
| `IgnoreList` | `{}` | Instances, class names or whole services to leave out, with their descendants. Example: `{ workspace.Map, "Sound", game.Lighting }`. |
| `IgnoreProperties` | `{}` | Properties never written: `"Transparency"` (every class) or `"Part.Color"` (one class). |
| `MaxDepth` | `1000` | Instances nested deeper than this move up under their ancestor at that depth. Nothing is dropped; only the nesting changes. Studio can't open files nested about 1,750 levels deep, and some games build towers like that to break saveinstances. `math.huge` turns it off. |
| `ExtraInstances` | `{}` | More instances to save in place mode, under `SleepySaves/Extra`. Example: something in CoreGui or a nil instance you hold a reference to. |
| `Anonymous` | `false` | Replace your Name and DisplayName with `Player`, and your UserId with `1`, in saved strings and scripts. A table such as `{ Name = "Builder", UserId = 2 }` picks the replacements. |

`IgnoreList`, `DecompileIgnore`, `IgnoreProperties` and `ExtraInstances` also accept a dictionary, the way USSI takes them: `{ Sound = true, [workspace.Map] = true }`.

## Scripts

| Option | Default | Description |
|---|---|---|
| `Decompile` | `true` | Decompile LocalScripts, ModuleScripts and client-run Scripts. With `false`, scripts already in the decompile cache still get their source. |
| `DecompileTimeout` | `30` | Seconds per script before giving up. |
| `SaveBytecode` | `true` | Put the bytecode (base64) in a comment inside scripts that couldn't be decompiled, so you can decompile them later. |
| `DecompileIgnore` | `{}` | Instances or class names whose scripts aren't decompiled (they get a short comment instead). |
| `DecompileCache` | `true` | Keep decompiled scripts in `SleepySaves/decompile-cache/<placeId>.json` and reuse them. The key is `getscripthash`, or md5 of the bytecode. |
| `DecompileThreads` | `1` | How many executor `decompile` calls may run at once. Only helps when your executor's `decompile` yields, for example when it calls a server. |
| `CrashGuard` | `true` | Note each script in a small file before decompiling it. A script still noted at the next start crashed the game. It's skipped from then on, or sent to the web decompiler when that's on, and it's remembered in the decompile cache. |
| `RetryCrashedScripts` | `false` | Decompile scripts that crashed an earlier save again. |
| `RecoverScriptsFromAssets` | `true` | A model inserted from a published asset keeps the asset's id in `SourceAssetId`. Sleepy Saves loads that asset (`InsertService:LoadLocalAsset`, else `game:GetObjects`) to get its scripts as published, with comments and original names. That works for server Scripts too, which otherwise can't be saved. With `true`, it's used for server Scripts and for scripts the decompiler fails on. With `"prefer"`, it's used for every script it covers. Changes the game made after publishing aren't in it, and the script says so in its first line. |
| `MaxAssetLoads` | `100` | Most assets loaded for that. |
| `AssetBudgetSeconds` | `60` | Time limit for loading them. |
| `SourceCache` | `nil` | `{ [script] = source }`: sources you already have, used as they are. |
| `BytecodeTimeout` | `3` | Seconds a `getscriptbytecode` call may take before the script is treated as having no bytecode. |
| `WebDecompile` | `false` | `true` (or `"fallback"`): scripts the executor can't decompile go to the web decompiler. That covers an error, a timeout, "failed" text, or empty output for real bytecode. `"prefer"`: every script goes to the web first, and the executor is the backup. **This sends the game's client bytecode to a third-party service.** Scripts the executor decompiled with some functions stubbed out ("irreducible bytecode cannot be decompiled safely") are sent too, and the version with fewer stubs is kept. |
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

On every service, Sleepy Saves:

- waits for `Retry-After` on a 429
- stops sending after a 401 or 403, or after 8 timeouts or server errors in a row
- treats an HTML page in place of source as a failure

## Hidden properties

| Option | Default | Description |
|---|---|---|
| `UseGetProperties` | `true` | Use `getproperties(instance)` bulk reads when the executor has it (Volt). It's checked on a test Part first: other executors have a function with that name that returns another shape, and then it isn't used. `gethiddenproperties(instance)` (every hidden value in one call) is used the same way, after the same kind of check. |
| `UseGetHiddenProperty` | `true` | `false` never calls `gethiddenproperty`. Turn it off if it crashes your executor. The engine serializer and the fallbacks still run. After a save that crashed while reading properties, the next save turns it off by itself, unless you set it. |
| `UseUGCValidation` | `"auto"` | `UGCValidationService:GetPropertyValue` reads hidden properties without any executor function. `"auto"` uses it when the executor has no working `gethiddenproperty` (as USSI does). `true` uses it after the other sources everywhere; `false` never. USSI's `RiskyServicesDisabled = { UGC = ... }` maps to this. |
| `UseSerializationService` | `true` | Use the engine serializer for properties scripts can't read. |
| `OracleClasses` | unions, MeshParts, Terrain, wraps, curves, AnimationClips, styles, Path2D, AnimationRigData, FaceControls, MaterialVariants, TerrainDetail, WeldConstraints, SurfaceAppearances, Humanoids, Decals, WrapTargets | Classes (and their subclasses) sent through the engine serializer. |
| `OracleBatch` | `64` | Instances per serializer call. |
| `UnreadableUnions` | `"keep"` | A union whose geometry couldn't be read loads invisible in Studio. Such unions are listed either way. With `"part"`, they're saved as Parts of the same size, position and color, so at least something is there. |
| `TreatUnionsAsParts` | `false` | Save every union and intersection as a Part (USSI's option). |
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
| `RecoverAnimations` | `true` | Load the KeyframeSequence behind every AnimationId found, with `KeyframeSequenceProvider`, and save it under `SleepySaves/Animations`. |
| `MaxAnimations` | `400` | Cap on the animations loaded. |
| `AnimBudgetSeconds` | `120` | Time limit. |

## Output

| Option | Default | Description |
|---|---|---|
| `Format` | `"binary"` | `"binary"` (`.rbxl` / `.rbxm`) or `"xml"` (`.rbxlx` / `.rbxmx`). |
| `Compress` | `true` | Compress binary chunks. `true` uses zstd through `EncodingService`, which is native on every client, and falls back to LZ4 when that isn't available. You can also pass `"zstd"`, `"lz4"` or `false`. On the 66k-instance test place, zstd took 3.3 s and made a 6.2 MB file. Luau LZ4 took 5.0 s for 12.3 MB. |
| `CompressionLevel` | `6` | zstd level, from 1 (fastest) to 22 (smallest). On the test place: level 1 was 7.7 MB in 0.12 s of compressing, 6 was 6.2 MB in 0.34 s, 9 was 5.9 MB in 0.49 s, and 15 was 5.5 MB in 2.65 s. |
| `UseEncodingService` | `true` | Use EncodingService for zstd, base64 and md5. Each is checked with a known answer first. |
| `VerifyWrite` | `true` | Read the binary file back and check it. If the executor mangled it, delete it and write XML instead. |
| `Folder` | `"SleepySaves"` | The output folder in the executor's workspace (`"SSI"` before 1.4.0; the old decompile cache there is still read). It may be nested (`"Saves/SleepySaves"`). Sleepy Saves writes a small test file into it first; when that fails (no `makefolder`, or a `writefile` that can't create folders), every file goes straight into the workspace folder. `""` does that on purpose. |
| `FileName` | `nil` | The default is `<place name> [<placeId>] <date>`. |
| `FlushBytes` | `4 MB` | With `appendfile`, the file is written in pieces of this size. |
| `WriteReport` | `true` | Write `... report.json`. |
| `WriteAssetManifest` | `true` | Write `... assets.json`. |
| `NativeCopy` | `true` | Also run the executor's own `saveplace` into `... native.rbxl` (Volt only). It roughly doubles the time spent decompiling. |
| `ShowStatus` | `true` | Show the progress label. |
| `AntiIdle` | `true` | Prevent the 20-minute idle kick during long saves. |
| `SafeMode` | `false` | Kick yourself after the streaming pass. Everything already loaded stays in memory, nothing streams out, and the server can't react during the save. It also turns on `KillAllScripts` and `BoostFPS`, unless you set those. |
| `KillAllScripts` | `false` | Before saving, disable the game's running LocalScripts and client Scripts. Disabling a script stops its threads and connections, including the modules it required, so anti-save code can't change things mid-save. The file still gets each script's own `Disabled` value. The game may stop responding afterwards; that's expected. With `getallthreads` and `getscriptfromthread`, it also closes threads that belong to game scripts (a module's loop keeps running after its script is disabled). Executor threads and Roblox's own are left alone. |
| `BoostFPS` | `false` | Turn 3D rendering off while saving, then back on. Less time goes to rendering, so the save is faster. |
| `Callback` | `nil` | `function(result)`, called when the save is done. See below. |
| `DataCallback` | `nil` | `function(data, format)`: gets the file contents, and no place file is written. `format` is `"binary"` or `"xml"`. Reports and the decompile cache are still written. |
| `ReadMe` | `true` | Put a `README` ModuleScript with notes and the run info in `SleepySaves`. |
| `ShutdownWhenDone` | `false` | Close the game a second after a successful save. |
| `CopyToClipboard` | `false` | Also put the file on the clipboard with `setrbxclipboard`, so you can paste it straight into Studio. Use it for small saves. |
| `OnProgress` | `nil` | `function(stage, done, total)`, called with the same progress the status line shows. |
| `ApiDumpURLs` | the Roblox-Client-Tracker Full-API-Dump, then API-Dump | Where the API dump comes from, in order. It's cached as `SleepySaves/api-dump-<version>.json`. |

### Callback result

```lua
{
	path = "SleepySaves/My Game [123] 2026-11-27 12-00-00.rbxl",
	format = "binary",   -- or "xml" (also when the binary write fell back to XML)
	bytes = 13249681,
	instances = 66082,
	properties = 1417415,
	scripts = { decompiled, web, failed, cached, fromDisk, server, ignored, empty },
	oracle = { instances, failed, batches },
	terrain = "smoothgrid" | "voxels" | "voxels (partial)" | "none",
	seconds = 10.6,
	timings = { apiDump = 0.05, collect = 0.3, hiddenProperties = 1.2, scripts = 0.3, write = 3.7, ... },
	data = nil,          -- the file contents, only when there's no appendfile (or in tests)
}
```

`path` is `nil` with `DataCallback`. `scripts.partial` counts scripts the decompiler left with stubbed-out functions, and `scripts.webCompleted` the ones the web decompiler finished. `incomplete` is set to a message when the file on disk still didn't match what was written after every retry. `scripts` also counts `fromAssets` (original sources recovered), `crashSkipped` and `versionProblems` (scripts the decompiler couldn't handle because of the bytecode version).

`timings` gives the seconds spent in each phase: `waitForGame`, `startup`, `apiDump`, `streaming`, `collect`, `animations`, `hiddenProperties`, `terrain`, `scripts` and `write`. It also has four parts measured inside those phases:

- `readProperties`
- `encode`
- `compress`
- `yielding`: time given back to the game so it doesn't freeze

The console prints the same numbers as `Time: ...` at the end, and `report.json` has them too.

## Coming from UniversalSynSaveInstance

`saveinstance.luau` takes USSI's snippet as it is. Only the repo URL changes:

```lua
local Params = { RepoURL = "https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/", SSI = "saveinstance" }
local synsaveinstance = loadstring(game:HttpGet(Params.RepoURL .. Params.SSI .. ".luau", true), Params.SSI)()
synsaveinstance({ timeout = 15, SaveBytecode = true })
-- also synsaveinstance(game, options), synsaveinstance(workspace.Map, options), synsaveinstance({ a, b }, options)
```

USSI's option names work with `sleepysaves.luau` too.

Two names exist in both tools with different meanings: `IgnoreNotArchivable` and `Callback`. They follow USSI's meaning in two cases: when you go through `saveinstance.luau`, or when the table contains any USSI-only name (`noscripts`, `timeout`, `FilePath`, `mode = "full"`, ...). Sleepy Saves' own `Mode` values (`"place"`, `"objects"`, `"scripts"`) don't count. Otherwise Sleepy Saves' meaning applies.

| USSI option | In Sleepy Saves |
|---|---|
| `mode = "full"` / `"optimized"` | `Mode = "place"` |
| `mode = "scripts"` | `ScriptsOnly = true`. USSI keeps the whole tree around each script; Sleepy Saves keeps only the path to it. |
| `mode = "invalidmode"` (or any other) | `Mode = "objects"` with `ExtraInstances` (and `Object`) as the objects |
| `Object` | the instance to save. `game` means the whole place. |
| `noscripts` | `Decompile = not noscripts` |
| `timeout` | `DecompileTimeout`; `-1` means no limit |
| `DecompileJobless` | `Decompile = false`. Sources already in the decompile cache are still used. |
| `FilePath` | `FileName` |
| `Callback` (USSI meaning) | `DataCallback`: the file contents, and no file is written |
| `IgnoreNotArchivable` (USSI meaning), `IgnoreArchivable` | the opposite of Sleepy Saves' `IgnoreNotArchivable`: `true` saves `Archivable = false` instances |
| `IgnoreDefaultProps` | `IgnoreDefaultProperties` |
| `RemovePlayerCharacters` | `SavePlayerCharacters = not RemovePlayerCharacters` |
| `IsolateLocalPlayer = true` | `SaveLocalPlayer = true` (already the default) |
| `IsolateLocalPlayerCharacter` | `SaveLocalCharacter` |
| `IgnoreSpecialProperties` | `UseGetHiddenProperty = not IgnoreSpecialProperties` |
| `IgnoreDefaultPlayerScripts` | `SkipRobloxDefaults` |
| `Binary` (Synapse) | `Format = "binary"` or `"xml"` |
| `CompressionMode`, `Compression` | `Compress` |
| `DisableCompression = true` | `Compress = false` |
| `Blacklist`, `ClassIgnoreList`, `IgnoreClasses`, `IgnoreInstances`, `InstanceIgnoreList`, `InstancesBlacklist` | `IgnoreList` |
| `DecompileScripts`, `Decompiler`, `ScriptDecompile`, `UseDecompiler`, `SaveScripts` | `Decompile` |
| `NoDecompile`, `SkipScripts`, `NullifyScripts` | `Decompile = false` |
| `DecompilerTimeout` | `DecompileTimeout` |
| `EmbedBytecode` | `SaveBytecode` |
| `IgnoreProperty` | `IgnoreProperties` |
| `SaveNil`, `SaveNilInstances` | `NilInstances` |
| `ShowProgress`, `Progress`, `Status`, `StatusText` | `ShowStatus` |
| `SaveCharacters` | `SavePlayerCharacters` |
| `Path` | `FileName` |
| `XML`, `NoXML`, `SaveAsBinary` | `Format` |
| `Model`, `SaveModel`, `Root` | `Object` |
| `Clipboard` | `CopyToClipboard` |
| `AnonymousMode` | `Anonymous` |
| `RiskyServicesDisabled = { Encoding = true }` | `UseEncodingService = false` |
| `SaveBytecode`, `DecompileIgnore`, `IgnoreList`, `IgnoreProperties`, `ExtraInstances`, `NilInstances`, `IgnoreDefaultProperties`, `ShowStatus`, `SafeMode`, `AntiIdle`, `Anonymous`, `ReadMe`, `ShutdownWhenDone`, `KillAllScripts`, `BoostFPS`, `MaxDepth`, `TreatUnionsAsParts`, `SourceCache`, `BytecodeTimeout`, `CopyToClipboard`, `RecoverScriptsFromAssets`, `CompressionLevel` | same name, same meaning |

Some USSI names are accepted but change nothing. Either Sleepy Saves already does the job on its own, or the option doesn't apply:

- `scriptcache`, `SaveCacheInterval`, `AlternativeWritefile`
- `SaveNotCreatable`, `NotCreatableFixes`, `NilInstancesFixes`
- `IsolatePlayers`, `SavePlayers`, `IsolateStarterPlayer`, `RemovePlayers`
- `IgnoreSharedStrings`, `SharedStringOverwrite`
- `IgnorePropertiesOfNotScriptsOnScriptsMode`, `IsModel`, `decomptype`, `__DEBUG_MODE`, `Debug`, `Verbose`
- `AvoidFileOverwrite`, `Overwrite` (Sleepy Saves' file names include the date and time)

The console lists the ones you passed, with the reason for each.

One difference in defaults: USSI leaves out nil instances and default property values unless you ask for them. Sleepy Saves saves both, because its goal is to save as much as possible.

## Testing

| Option | Description |
|---|---|
| `Env` | A table whose functions replace executor globals (`writefile`, `decompile`, `request`, ...). `Env.capture = function(data, format)` takes the output instead of writing a file. `Env.trace = function(line)` gets every log line and warning. `Env.noEncodingService = true` acts as if EncodingService weren't there. A key set to `false` hides that function. |
| `TestExports` | Return the internal modules (`Binary`, `Oracle`, `Scripts`, `Web`, codecs) instead of saving. |
| `SkipLoadWait` | Don't wait (up to 30 s) for `game:IsLoaded()`. |
