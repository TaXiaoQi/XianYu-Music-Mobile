import 'dart:collection';

/// 进程内 LRU 有界缓存：按插入顺序淘汰最旧条目，可选字节预算。
///
/// 实现 [Map] 接口，可直接替换原先裸 `Map` 字段并继续传给现有调用方。
class BoundedCache<K, V> extends MapBase<K, V> {
  BoundedCache(this.maxEntries, {this.maxBytes, int Function(V value)? sizeOf})
    : assert(maxEntries > 0, 'maxEntries must be positive'),
      assert(maxBytes == null || maxBytes > 0, 'maxBytes must be positive'),
      _sizeOf = sizeOf;

  final int maxEntries;
  final int? maxBytes;
  final int Function(V value)? _sizeOf;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();
  int _bytes = 0;

  int _valueSize(V value) {
    final fn = _sizeOf;
    if (fn == null) return 0;
    final size = fn(value);
    return size < 0 ? 0 : size;
  }

  void _removeEntry(Object? key) {
    final existing = _map.remove(key);
    if (existing != null) {
      _bytes -= _valueSize(existing);
      if (_bytes < 0) _bytes = 0;
    }
  }

  void _evictIfNeeded() {
    while (_map.length > maxEntries) {
      _removeEntry(_map.keys.first);
    }
    final budget = maxBytes;
    if (budget == null) return;
    // 至少保留最新一条，避免单条超过预算时把刚写入的值立刻丢掉。
    while (_bytes > budget && _map.length > 1) {
      _removeEntry(_map.keys.first);
    }
  }

  @override
  V? operator [](Object? key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key) as V;
    _map[key as K] = value; // 命中后移到末尾，保持 LRU 顺序。
    return value;
  }

  @override
  void operator []=(K key, V value) {
    _removeEntry(key);
    _map[key] = value;
    _bytes += _valueSize(value);
    _evictIfNeeded();
  }

  @override
  V? remove(Object? key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key) as V;
    _bytes -= _valueSize(value);
    if (_bytes < 0) _bytes = 0;
    return value;
  }

  @override
  void clear() {
    _map.clear();
    _bytes = 0;
  }

  @override
  bool containsKey(Object? key) => _map.containsKey(key);

  @override
  bool containsValue(Object? value) => _map.containsValue(value);

  @override
  int get length => _map.length;

  @override
  bool get isEmpty => _map.isEmpty;

  @override
  bool get isNotEmpty => _map.isNotEmpty;

  @override
  Iterable<K> get keys => _map.keys;

  @override
  Iterable<V> get values => _map.values;

  @override
  Iterable<MapEntry<K, V>> get entries => _map.entries;
}

/// 进程内 LRU 有界集合，语义同 [Set.add]（首次新增返回 true）。
class BoundedSet<T> extends SetBase<T> {
  BoundedSet(this.maxEntries) : assert(maxEntries > 0);

  final int maxEntries;
  final LinkedHashSet<T> _set = LinkedHashSet<T>();

  @override
  bool add(T value) {
    final existed = _set.remove(value);
    _set.add(value);
    while (_set.length > maxEntries) {
      _set.remove(_set.first);
    }
    return !existed;
  }

  @override
  bool contains(Object? element) => _set.contains(element);

  @override
  T? lookup(Object? element) => _set.lookup(element);

  @override
  bool remove(Object? value) => _set.remove(value);

  @override
  void clear() => _set.clear();

  @override
  Iterator<T> get iterator => _set.iterator;

  @override
  int get length => _set.length;

  @override
  Set<T> toSet() => _set.toSet();
}
