using System.Collections.Generic;
using System.Linq;
using Xunit;

namespace Bubilator88.Windows.Tests;

public sealed class RecentDiskTests
{
    [Theory]
    [InlineData(@"C:\d\Game 10.d88", @"C:\d\Game 2.d88")]            // numbers by value
    [InlineData(@"C:\d\Game2.d88", @"C:\d\Game.d88")]               // a name that starts another comes first
    [InlineData(@"C:\d\Disk 2\GAME.d88", @"C:\d\Disk 1\GAME.d88")] // the same name goes by folder
    public void InDriveOrder_GoesByName_WhateverOrderTheyComeIn(string second, string first)
    {
        Assert.Equal([first, second], RecentDisk.InDriveOrder([second, first]));
        Assert.Equal([first, second], RecentDisk.InDriveOrder([first, second]));
    }

    [Fact]
    public void Pair_IsOneEntry_ApartFromItsDisksAlone()
    {
        var list = new List<RecentDisk>();
        RecentDisk.AddToTop(list, new(@"C:\d\A.d88"), 10);
        RecentDisk.AddToTop(list, new(@"C:\d\A.d88", @"C:\d\B.d88"), 10);
        RecentDisk.AddToTop(list, new(@"C:\d\C.d88"), 10);
        RecentDisk.AddToTop(list, new(@"c:\D\a.d88", @"C:\d\b.d88"), 10);

        Assert.Equal(["a.d88 + b.d88", "C.d88", "A.d88"], list.Select(e => e.MenuTitle.Split("  —  ")[0]));
    }

    [Fact]
    public void AddToTop_DropsTheOldestPastTheLimit()
    {
        var list = new List<RecentDisk>();
        foreach (string name in new[] { "A", "B", "C" }) RecentDisk.AddToTop(list, new(name), 2);
        Assert.Equal(["C", "B"], list.Select(e => e.Path));
    }

    [Fact]
    public void Serialized_RoundTrips_AndReadsEntriesFromBeforePairs()
    {
        var pair = new RecentDisk(@"C:\d\A.d88", @"C:\d\B.d88");
        Assert.Equal(pair, RecentDisk.Parse(pair.Serialized));
        Assert.Equal([@"C:\d\A.d88", @"C:\d\B.d88"], pair.Paths);

        var single = RecentDisk.Parse(@"C:\d\A.d88");
        Assert.Null(single.Companion);
        Assert.Equal(@"C:\d\A.d88", single.Serialized);
        Assert.Equal(@"A.d88  —  C:\d", single.MenuTitle);
    }
}
