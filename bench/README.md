# Benchmark scripts

These scripts reproduce [BENCHMARK.md](../BENCHMARK.md). They run in Roblox Studio (command bar or plugin context), plus [Lune](https://github.com/lune-org/lune) to move files in and out. No executor is needed: both tools run with a simulated executor environment.

## 1. Pack the inputs (Lune)

```sh
lune run pack_module.lune.luau ../sleepysaves.luau ssi.rbxm SSI_Module
lune run pack_dump.lune.luau Full-API-Dump.json dump.rbxm   # from MaximumADHD/Roblox-Client-Tracker
lune run pack_fork.lune.luau saveinstance.luau fork.rbxm      # the fork's file
```

`pack_fork` changes nothing in the fork except its `game:HttpGet` calls, which are pointed at a local stub. The repos it downloads from no longer exist, and no remote code should run during a benchmark anyway.

Insert `ssi.rbxm`, `dump.rbxm` and `fork.rbxm` into ServerStorage.

## 2. Run in Studio

1. `1_build_testset.luau` creates `workspace.SSI_BinTest`, a folder covering every value type. It also picks a 150 to 2,500 instance Model or Folder with meshes or unions from the open place as `_G.SSI_MAP`.
2. `2_create_harness.luau` creates `ServerStorage.SSI_Harness`: a runner for Sleepy Saves with a fake executor environment, a reader for the engine's binary format, and a column comparison.
3. `3_run_both.luau` saves the same objects with the fork and with Sleepy Saves (XML and binary). It leaves both XML outputs in `ServerStorage.SSI_StashFork` / `SSI_StashOursXml`, split into ModuleScripts of 190,000 characters each.

## 3. Load the XML outputs back

Studio can't parse XML from a script, so the XML files go out to disk and back in:

```sh
# after exporting the two stash folders from Studio as .rbxm
lune run unstash.lune.luau stash_fork.rbxm fork_model.rbxmx
lune run unstash.lune.luau stash_ours.rbxm ours_model.rbxmx
```

Import `fork_model.rbxmx` into a Folder `ServerStorage.SSI_ImpFork`, and `ours_model.rbxmx` into `ServerStorage.SSI_ImpOurs`.

## 4. Compare

`4_compare.luau` compares every instance of each copy with the original. For each one it takes a childless engine `Clone()`, serializes it with `SerializationService`, and compares every property column byte for byte. Sleepy Saves' binary output is loaded directly with `DeserializeInstancesAsync`. The result is JSON: values compared, values identical, and which properties differ on how many instances.

Delete the test objects and the imported folders afterwards. Don't save the place with them in it.
