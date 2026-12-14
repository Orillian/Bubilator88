using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace Bubilator88.Windows;

// Source-generated serializers: NativeAOT cannot use reflection-based
// System.Text.Json. Contexts for types the test project links in live next to
// those types (CheatJsonContext in Cheats.cs, SaveMetaJsonContext in
// WinSaveState.cs).

/// <summary>Settings and recent files: System.Text.Json defaults.</summary>
[JsonSerializable(typeof(MainWindow.AppSettings))]
[JsonSerializable(typeof(List<string>))]
internal sealed partial class AppJsonContext : JsonSerializerContext
{
}
