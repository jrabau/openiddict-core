# build-net10 — net10.0, Arcade-free shims for the OpenIddict server stack

This folder lets a neighbouring .NET 10 project `ProjectReference` the OpenIddict
**server / validation / EF Core / Quartz** assemblies directly from source, built
as **net10.0 only** and **without the Arcade toolchain** — while leaving the
original repository completely untouched so upstream updates can still be merged.

## Why this exists

The repo's root `Directory.Build.props` / `Directory.Build.targets` do an
**unconditional** `<Import Sdk="Microsoft.DotNet.Arcade.Sdk" />`. Any
`ProjectReference` to a `src/**/*.csproj` therefore drags in:

- the full Arcade SDK + its beta feeds (`dotnet-eng`, `dotnet-tools`),
- Central Package Management,
- `TreatWarningsAsErrors`,
- six target frameworks (`net462;net472;net48;net8.0;net9.0;net10.0`).

MSBuild walks **up** the directory tree to the first `Directory.Build.props`, so
the `src/*.csproj` always inherit that Arcade props. We can't edit those files
without creating merge friction.

## How it works (Strategy C — parallel, non-destructive build files)

Everything here is **added** files; nothing under `src/`, the root
`Directory.Build.*`, `global.json`, or the root `NuGet.config` is modified.

- **`Directory.Build.props`** — this is the *root* props for the shims. Because
  it has **no** `<Import Sdk="Arcade">`, MSBuild stops walking here and the Arcade
  parent above is never seen by the shims. It sets `net10.0`, `LangVersion 14`
  (the shared polyfills use C# 14 extension members), disables CPM / warnings-as-
  errors / signing, reproduces the exact net10.0 `SUPPORTS_*` `DefineConstants`
  from the upstream `Directory.Build.targets`, and re-creates the
  `IncludeInternalExtensions` mechanism (links `../shared/OpenIddict.Extensions/*.cs`).
- **`Directory.Build.targets`** — empty; present only to stop the walk-up to the
  Arcade targets.
- **`Directory.Packages.props`** — neutral/empty; present only to stop the walk-up
  to the Arcade CPM file. CPM is off; every shim pins package versions explicitly.
- **`NuGet.config`** — nuget.org **only** (clears inherited sources *and* the
  package-source-mapping). Proves no Arcade beta feed is needed.
- **`*.Build.csproj`** — one shim per server project. Each compiles the **original**
  sources via `<Compile Include="..\src\<Project>\**\*.cs" />`, mirrors the original
  `ProjectReference` graph (pointing at sibling shims), re-declares the global
  `<Using>`s, and pins its `PackageReference`s to the net10.0 versions taken from
  the upstream `Directory.Packages.props`.
- **`generated/OpenIddictResources.g.cs`** — see "The one tricky bit" below.

Each shim builds into its own `obj/<Name>/` and `bin/<Name>/` subfolder (a shared
`obj/` corrupts the ProjectReference graph — `MSB4006` circular dependency).

## Minimal server graph (what gets shimmed)

The consumer needs: `OpenIddict.AspNetCore`, `OpenIddict.EntityFrameworkCore`,
`OpenIddict.Quartz`, `OpenIddict.Validation.AspNetCore`,
`OpenIddict.Validation.SystemNetHttp`, `OpenIddict.Abstractions`.

`OpenIddict.AspNetCore` and the `OpenIddict` meta-package are **pure meta-packages
with zero source** — and the meta `OpenIddict.csproj` is what drags in the entire
**client** side (incl. `OpenIddict.Client.WebIntegration` and its heavy Scriban
source generator). We therefore **bypass both metas** and shim only the leaves the
server actually needs. `AddOpenIddict()` lives in `OpenIddict.Abstractions`;
`.UseAspNetCore()` lives in the respective `*.AspNetCore` projects — so a consumer
just references the individual shims below instead of the `OpenIddict.AspNetCore`
meta. **No client assembly is built. WebIntegration / Scriban is never touched.**

Shimmed (13 projects):

```
OpenIddict.Abstractions
OpenIddict.Core                         -> Abstractions
OpenIddict.Server                       -> Abstractions
OpenIddict.Server.AspNetCore            -> Server          (+ FrameworkReference AspNetCore.App)
OpenIddict.Server.DataProtection        -> Server
OpenIddict.Validation                   -> Abstractions
OpenIddict.Validation.AspNetCore        -> Validation      (+ FrameworkReference AspNetCore.App)
OpenIddict.Validation.DataProtection    -> Validation
OpenIddict.Validation.ServerIntegration -> Server, Validation
OpenIddict.Validation.SystemNetHttp     -> Validation
OpenIddict.EntityFrameworkCore.Models   -> (leaf)
OpenIddict.EntityFrameworkCore          -> Core, EntityFrameworkCore.Models
OpenIddict.Quartz                       -> Core
```

## The one tricky bit: the resource (`SR`) class

`OpenIddict.Abstractions` owns the only `.resx` (`OpenIddictResources`). The
strongly-typed accessor — the `SR` class with `ID0xxx` constants, `FormatID0xxx`
methods and `GetResourceString`, used **cross-assembly** by every server lib, hence
generated as **public** — is produced by an **Arcade build task**
(`GenerateResxSource`), which is **not** in the stock .NET SDK.

To stay 100% Arcade-free at build time, that class is **pre-generated once** into
`generated/OpenIddictResources.g.cs` (public, byte-for-byte what Arcade emits) and
checked in; `OpenIddict.Abstractions.Build.csproj` compiles it directly and embeds
the raw `.resx` so `ResourceManager` resolves strings at runtime.

If an upstream merge changes `OpenIddictResources.resx`, regenerate it:

```bash
export DOTNET_ROOT=/home/jonathan/.dotnet PATH=/home/jonathan/.dotnet:$PATH
./regenerate-resources.sh
```

(That script is the **only** thing that touches Arcade, and only the single
`GenerateResxSource` task assembly from the NuGet cache — never the Arcade SDK
import, feeds, or orchestration. It is not part of the normal build.)

## Building

```bash
export DOTNET_ROOT=/home/jonathan/.dotnet PATH=/home/jonathan/.dotnet:$PATH
cd build-net10
dotnet build OpenIddict.Server.AspNetCore.Build.csproj      # + the other leaves
```

All 13 shims build with **0 errors** on the local SDK (10.0.301), restoring only
mainstream nuget.org packages (`Microsoft.Extensions.*`, `Microsoft.IdentityModel.*`,
`Microsoft.EntityFrameworkCore.Relational`, `Quartz.Extensions.DependencyInjection`,
`System.Security.Cryptography.Xml`, `Microsoft.AspNetCore.DataProtection`,
`Microsoft.Extensions.Http.Polly` / `.Resilience`). No Arcade package is restored.

## Consuming from the neighbouring project

Add `ProjectReference`s to the shim `.csproj` files you need, e.g.:

```xml
<ItemGroup>
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Server.AspNetCore.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Server.DataProtection.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Validation.AspNetCore.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Validation.DataProtection.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Validation.ServerIntegration.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Validation.SystemNetHttp.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.EntityFrameworkCore.Build.csproj" />
  <ProjectReference Include="../../openiddict-core/build-net10/OpenIddict.Quartz.Build.csproj" />
</ItemGroup>
```

`AddOpenIddict().AddServer().UseAspNetCore()` / `.AddValidation()` /
`.UseEntityFrameworkCore()` were smoke-tested end-to-end (services resolve from DI
at runtime). The shim assemblies are **unsigned** — fine because the server graph
has no `InternalsVisibleTo`; if your consumer is strong-named, reference these as
ordinary (unsigned) project references.

## Surviving upstream merges

- The shims compile `..\src\<Project>\**\*.cs` with a wildcard, so when you pull an
  upstream update the moved/added/removed `.cs` are picked up automatically.
- Package versions are pinned in the shims. After a major upstream bump, re-sync
  them from the net10.0 column of `../Directory.Packages.props` (and re-sync the
  `SUPPORTS_*` constants in `Directory.Build.props` from `../Directory.Build.targets`
  if the feature matrix changed).
- If the resx changed, run `./regenerate-resources.sh`.
- If upstream adds a new global `<Using>` or a new `PackageReference` to a shimmed
  project, mirror it in the corresponding `*.Build.csproj`.

## Pitfalls encountered (recorded for future maintenance)

- **No `InternalsVisibleTo`** anywhere in the server `src/` graph — unsigned shims
  link cleanly; nothing to replicate.
- **`IncludeInternalExtensions`** (root props) links shared `OpenIddict.Extensions`
  helpers/polyfills into each lib; reproduced here. `OpenIddict.EntityFrameworkCore.Models`
  opts out (`IncludeInternalExtensions=false`), mirrored in its shim.
- **C# 14**: `OpenIddictPolyfills.cs` uses `extension(...)` members → `LangVersion 14`.
- **Resx source generation is Arcade-only**, not stock SDK → pre-generated + checked in.
- **Shared `obj/` collides** across side-by-side shims (`MSB4006`) → per-project
  `obj/<Name>` and `bin/<Name>`.
- **Root `packageSourceMapping`** pins everything to the Azure feeds; the local
  `NuGet.config` must `<clear />` both the sources and the mapping, else nuget.org
  is "not considered" and restore fails (`NU1100`).
- The **meta `OpenIddict.csproj`** pulls the whole client side incl. WebIntegration
  + Scriban generator → bypassed by referencing leaves directly.
