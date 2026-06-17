#!/usr/bin/env bash
#
# Regenerate build-net10/generated/OpenIddictResources.g.cs from the upstream
# resx (../src/OpenIddict.Abstractions/OpenIddictResources.resx).
#
# WHY THIS EXISTS
# ---------------
# The strongly-typed resource accessor class (the "SR" class: ID0xxx constants,
# FormatID0xxx methods, GetResourceString) is produced by an ARCADE BUILD TASK
# (Microsoft.DotNet.Arcade.Sdk.GenerateResxSource), which is NOT part of the
# stock .NET SDK. To keep the net10.0 shim build 100% Arcade-free, we pre-generate
# that class ONCE and check it in. Re-run this script only when the upstream
# OpenIddictResources.resx changes (e.g. after merging an upstream update that
# adds/changes resource strings) and the shim build starts failing with missing
# SR.ID0xxx / SR.FormatID0xxx members.
#
# It builds a throwaway project that DOES import the single Arcade GenerateResxSource
# target (pointing at the cached Arcade task assembly), captures its output, applies
# the same internal->public visibility override Arcade applies, and writes the result
# to generated/OpenIddictResources.g.cs as UTF-8.
#
# Requirements: DOTNET_ROOT/PATH set to the local SDK; the Arcade SDK package
# (Microsoft.DotNet.Arcade.Sdk, version below) present in the NuGet cache. That
# package is only needed for THIS regeneration step, never for the normal shim build.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCADE_VERSION="10.0.0-beta.25562.108"
RESX="$HERE/../src/OpenIddict.Abstractions/OpenIddictResources.resx"
OUT="$HERE/generated/OpenIddictResources.g.cs"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/ResGen.csproj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <GenerateResxSourceEmitFormatMethods>true</GenerateResxSourceEmitFormatMethods>
  </PropertyGroup>
  <ItemGroup>
    <EmbeddedResource Include="$RESX">
      <GenerateSource>true</GenerateSource>
      <GenerateResourcesCodeAsConstants>true</GenerateResourcesCodeAsConstants>
      <Namespace>OpenIddict.Abstractions</Namespace>
      <ClassName>OpenIddict.Abstractions.OpenIddictResources</ClassName>
    </EmbeddedResource>
    <PackageReference Include="Microsoft.DotNet.Arcade.Sdk" Version="$ARCADE_VERSION"
                     GeneratePathProperty="true" ExcludeAssets="all" PrivateAssets="all" />
  </ItemGroup>
  <PropertyGroup>
    <ArcadeSdkBuildTasksAssembly>\$(PkgMicrosoft_DotNet_Arcade_Sdk)/tools/net/Microsoft.DotNet.Arcade.Sdk.dll</ArcadeSdkBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="\$(PkgMicrosoft_DotNet_Arcade_Sdk)/tools/GenerateResxSource.targets" />
  <!-- Same visibility override Arcade applies via OverrideResourcesVisibility. -->
  <Target Name="OverrideResourcesVisibility" Condition=" @(EmbeddedResourceSGResx) != '' " AfterTargets="_GenerateResxSource">
    <WriteLinesToFile File=" %(EmbeddedResourceSGResx.SourceOutputPath) "
        Lines=" \$([System.IO.File]::ReadAllText(%(EmbeddedResourceSGResx.SourceOutputPath))
            .Replace('internal const', 'public const')
            .Replace('internal static', 'public static')
            .Replace('static partial class', 'partial class')) "
        Overwrite="true" Encoding="Unicode" />
  </Target>
</Project>
EOF

echo "Building throwaway resource generator..."
dotnet build "$TMP/ResGen.csproj" -v q --nologo

GEN="$(find "$TMP/obj" -name 'OpenIddict.Abstractions.OpenIddictResources.cs' | head -1)"
if [[ -z "$GEN" ]]; then
  echo "ERROR: generated resource source not found." >&2
  exit 1
fi

mkdir -p "$HERE/generated"
# Arcade emits UTF-16; convert to UTF-8 for the checked-in file.
iconv -f UTF-16 -t UTF-8 "$GEN" > "$OUT"

echo "Wrote $OUT"
echo "Constants: $(grep -c 'public const string @ID' "$OUT")   Format methods: $(grep -c 'public static string FormatID' "$OUT")"
