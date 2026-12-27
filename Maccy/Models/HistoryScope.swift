enum HistoryScope: Equatable {
  case history
  case board(Board)
  /// Saved tokens. They are not history items, so every item list is empty here.
  case vault
}
