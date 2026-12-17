/// The kind of system App Center runs on.
enum SystemKind {
  /// A classic Ubuntu system, with debs and snaps.
  classic,

  /// Ubuntu Core Desktop, where everything is a snap.
  core;

  /// Whether a package can be installed here, given whether its confinement
  /// is [classic]. Core Desktop can't install classic confinement.
  bool canInstall({required bool classic}) => this != core || !classic;
}
