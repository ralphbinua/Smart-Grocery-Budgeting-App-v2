class Store {
  final String id;
  final String name;

  const Store({required this.id, required this.name});

  static List<Store> get defaultStores => [
    Store(id: 'store_main', name: 'Mang Juan Store'),
  ];

  @override
  String toString() => name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Store && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
