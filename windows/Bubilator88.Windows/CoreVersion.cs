using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.Json;

namespace Bubilator88.Windows;

/// <summary>The version of Bubilator88Core this app was built with
/// (mirrors Bubilator88/Utilities/CoreVersion.swift).</summary>
internal static class CoreVersion
{
    /// <summary>Null when neither source of <see cref="Resolve"/> names a version.</summary>
    internal static string? Current { get; } = Load();

    /// <param name="localBuild">What scripts/build-windows-package.ps1 passes
    /// when the core clone is not at the pinned revision. Empty in every other
    /// build.</param>
    /// <param name="manifest">Shared/BlankDisks/manifest.json, which records the
    /// pinned core; CI fails when it differs from Package.resolved.</param>
    internal static string? Resolve(string? localBuild, string? manifest)
    {
        if (!string.IsNullOrEmpty(localBuild)) return localBuild;
        if (manifest is null) return null;
        try
        {
            using var document = JsonDocument.Parse(manifest);
            return document.RootElement.ValueKind == JsonValueKind.Object
                && document.RootElement.TryGetProperty("core_version", out var version)
                && version.ValueKind == JsonValueKind.String
                ? version.GetString() : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static string? Load()
    {
        var assembly = typeof(CoreVersion).Assembly;
        string? localBuild = assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .FirstOrDefault(attribute => attribute.Key == "B88CoreVersion")?.Value;
        using var stream = assembly.GetManifestResourceStream("Bubilator88.BlankDisks.manifest.json");
        if (stream is null) return Resolve(localBuild, null);
        using var reader = new StreamReader(stream);
        return Resolve(localBuild, reader.ReadToEnd());
    }
}
