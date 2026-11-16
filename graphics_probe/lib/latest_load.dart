/// Keeps the applied label/data paired; a failed or stale attempt never wins.
final class LatestLoad<T> {
  LatestLoad({
    required this.disposeValue,
    required this.retireValue,
    required this.changed,
  });
  final void Function(T) disposeValue, retireValue;
  final void Function() changed;
  T? value;
  Object? error;
  bool busy = false, _closed = false;
  int _revision = 0;

  Future<bool> reload(Future<T> Function() build) async {
    if (_closed) return false;
    final revision = ++_revision;
    busy = true;
    changed();
    try {
      final next = await build();
      if (_closed || revision != _revision) {
        disposeValue(next);
        return false;
      }
      final old = value;
      value = next;
      error = null;
      busy = false;
      changed();
      if (old != null) retireValue(old);
      return true;
    } catch (failure) {
      if (!_closed && revision == _revision) {
        error = failure;
        busy = false;
        changed();
      }
      return false;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _revision++;
    final old = value;
    value = null;
    if (old != null) disposeValue(old);
  }
}
