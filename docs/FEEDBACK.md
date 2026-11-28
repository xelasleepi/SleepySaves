# What people reported, and what Sleepy Saves does about it

This page goes through what users of UniversalSynSaveInstance (USSI) reported, and how Sleepy Saves handles each case. The GitHub issue tracker of `luau/UniversalSynSaveInstance` has been deleted; the issue numbers and titles below come from search-engine copies of those pages. USSI itself continues at [codeberg.org/phoriah/UniversalSynSaveInstance](https://codeberg.org/phoriah/UniversalSynSaveInstance), so where USSI fixed something since, this page says so.

Each line points to a test or check: *Lune* means `tests/run.lune.luau` (runs on every push), and *Studio* means checked in Roblox Studio.

## "It says Saved, but the file is 1 KB / 32 bytes" (#193, #216)

The most common report. The executor's `writefile` cut the file off (seen on Android emulators), and nothing checked.

**What Sleepy Saves does:**

1. **Reads every file back** (binary and XML). It checks the length, the `<roblox` start and the `</roblox>` end.
2. **Writes it again another way** when the check fails: one `writefile` instead of `appendfile`, then `appendfile` pieces of 1 MB, 64 KB and 8 KB.
3. **Falls back to XML** for a binary file, which helps executors that stop at the first NUL byte.
4. **Never says done when it isn't.** If nothing works, the status line and `result.incomplete` say the file is incomplete, and `DataCallback` can take the data instead.

*Lune: a `writefile` that cuts writes over 10 KB, one that stops at NUL bytes, and one that keeps 32 bytes.*

## The game crashes while saving (#45, #83, #138, #197)

The workaround in #197 was `noscripts = true`. A decompiler that crashes on one script crashes every save of that game at the same place.

**What Sleepy Saves does:**

- **Crash guard.** Before each executor decompile, the script is noted in a small file. A script still noted at the next start crashed the game. It's skipped from then on, or sent to the web decompiler when that's on. `RetryCrashedScripts = true` tries it again.
- **Saves progress.** The decompile cache is saved every 10 seconds while decompiling, so a crash doesn't lose the scripts already done.
- **Remembers the phase.** `last-run.json` records the phase a save is in. After a crash while reading properties, the next save turns `gethiddenproperty` off; after a second one, `getproperties` too. After a crash in the engine serializer or the streaming pass, it turns those off. Options you set yourself are never changed.

*Lune: both cases are run by saving the "disk" at the moment of the crash and starting the next save from it.*

## Scripts don't decompile: "Bytecode version (12) unhandled", "irreducible bytecode" (#201, #203, #207)

The executor's decompiler is older than the game's bytecode.

**What Sleepy Saves does:**

- **Recognises these messages** as failures, instead of saving them as the script's source.
- **Suggests the fix.** When three or more scripts fail this way, Sleepy Saves says so and points to `WebDecompile = true`, which sends just those scripts to luacid.dev.
- **Uses the published source** when the script came from a published asset (see below).

## Unions are invisible, "geometry holders were empty" (#219, #222)

Union shapes live in hidden properties. Without a way to read them, a union loads invisible.

**What Sleepy Saves does:**

- **Reads them through the engine serializer** (SerializationService), which needs no executor function. *Studio: the union in the test set round-trips byte for byte.*
- **Lists the unions it couldn't read** in the console and `report.json`.
- **`UnreadableUnions = "part"`** saves just those as Parts of the same size, position and color. `TreatUnionsAsParts` (USSI's option) converts every union.

*Lune: an unreadable union is reported, then saved as a matching Part.*

## Files that won't open in Studio (#66, #161, #192)

- **#66:** `SaveBytecode` broke the file. Sleepy Saves puts bytecode in a base64 comment, which is always valid text.
- **#192:** a property of a hidden service (`UserInputService.MouseIconContent`) broke the file. Sleepy Saves saves only the children of services it doesn't know, never their properties.
- **#161:** "Everything untextured or giant". Sleepy Saves' own property list is checked by the engine round trip. *Studio: 35,154 / 35,160 values identical.*
- **Very deep trees.** USSI found that Studio can't open files nested about 1,750 levels deep. Sleepy Saves moves anything deeper than `MaxDepth` (1,000) up under its ancestor at that depth, so nothing is lost. Its XML writer no longer uses recursion, so deep trees can't overflow it. *Lune: 40 levels with `MaxDepth = 10`, and 6,000 levels in XML.*

## Collision groups and collision fidelity (#211, #213)

Sleepy Saves writes each part's `CollisionGroup` and `CollisionFidelity`, plus Workspace's registered collision groups, encoded from PhysicsService.

## Saving only some instances (#214)

`loadstring(...)(workspace.Map)`, `loadstring(...)({ a, b })`, or `Mode = "objects"`.

## Progress and error reports (#151, #215)

**Progress.** The status line shows a percentage and an estimate of the time left for each phase. `OnProgress(stage, done, total)` gets the same numbers.

**`report.json`** now has a `problems` section:

- every script that failed, with the reason
- every property no source could read, with how many instances it affected
- crashed scripts that were skipped
- the previous run's crash, if any
- any write problem

It also records the seconds spent in each phase.

## Players and characters (#2, #204, #209)

Sleepy Saves never writes Player objects, which Studio can't load anyway. Your own PlayerGui, PlayerScripts and Backpack go to `SleepySaves`. Characters are saved only with `SavePlayerCharacters` / `SaveLocalCharacter`.

## Things current USSI does that Sleepy Saves does too now

| USSI | Sleepy Saves |
|---|---|
| zstd chunks through EncodingService | the default, `Compress = "zstd"`. *Studio: the whole place saves in 3.3 s instead of 5.0 s, at 6.2 MB instead of 12.3 MB.* |
| `RecoverScriptsFromAssets` | the same idea, under the same option name. Scripts in a model inserted from a published asset get the source as published, server Scripts included. Sleepy Saves uses it for server Scripts and for scripts the decompiler fails on, or for all of them with `"prefer"`. |
| `KillAllScripts`, `BoostFPS` | both. KillAllScripts disables the game's running LocalScripts and client Scripts, which stops their threads and connections. The file still gets each script's own `Disabled` value. |
| `MaxDepth`, `TreatUnionsAsParts`, `SourceCache`, `BytecodeTimeout`, `CopyToClipboard` | all, with the same names |
| its long list of option aliases | understood (see [OPTIONS.md](OPTIONS.md#coming-from-universalsynsaveinstance)) |

Sleepy Saves' KillAllScripts doesn't close every Lua thread or hook game functions the way USSI's does. That is harder to undo and couldn't be tested without an executor.
