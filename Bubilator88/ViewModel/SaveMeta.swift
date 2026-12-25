import Foundation

/// App-level metadata saved alongside the machine state, as JSON in the
/// `.b88s` file's `AMTA` section.
///
/// The desktop widget (`SaveSlotSummary`) and the Quick Look preview decode
/// the same JSON, so the property names are the file format: do not rename
/// them.
struct SaveMeta: Codable {
  var bootMode: String
  var clock8MHz: Bool
  /// Monitor type (DIP SW1 bit 8) the state was captured under.
  ///
  /// It has to travel with the state even though DIP switches do not, and
  /// the difference is that this one has a *consequence* baked into the
  /// serialized machine: the CRTC geometry software programmed after
  /// reading port 0x40 bit 1. Restoring 25×16 = 448 lines into a machine
  /// running at 15,980 Hz yields 35.7Hz — a combination no real machine can
  /// be in, because on a 15kHz monitor the ROM programs 25×8 = 256 instead.
  ///
  /// Optional so states written before 1.5.0 still decode; see
  /// `EmulatorViewModel.applySaveState` for why they default to 24kHz.
  var monitorType: Int?
  /// Memory wait DIP (SW1-6) the state was captured under. It only changes
  /// the speed, like the clock, and travels for the same reason. Optional
  /// so older states decode; they keep the current setting.
  var memoryWaitDip: Bool?
  var disk0: String?
  var disk1: String?
  var drive0Name: String?
  var drive1Name: String?
  var drive0FileName: String?
  var drive1FileName: String?
  var drive0SourceURL: String?
  var drive1SourceURL: String?
  var drive0ImageIndex: Int?
  var drive1ImageIndex: Int?
  var drive0ArchiveEntry: String?
  var drive1ArchiveEntry: String?
  /// Cassette metadata (nil fields when no tape was mounted). The tape
  /// bytes themselves round-trip via the CMT section in the state file
  /// proper; these are only for restoring the UI's mount display.
  var tapeName: String?
  var tapeSourceURL: String?
  var tapeFormatT88: Bool?
  /// The CD in the drive. Unlike a tape, the disc is not inside the state
  /// file — only the drive's position is — so it is mounted again from here.
  var cdName: String?
  var cdSourceURL: String?
  /// Set when `bootMode` and `clock8MHz` are what a message on screen asked
  /// for, so that loading does not make them the user's settings.
  var promptedSetup: PromptedSetup?
  /// The name of the disk or CD the machine booted from
  /// (`EmulatorViewModel.game`), which a disk swapped in since does not change.
  /// Optional so older states decode; they go by what the state has in.
  var bootDiskFile: String?
}
