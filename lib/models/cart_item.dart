class CartItem {
  final String id;
  final String name;
  final double price;
  final String category;
  final Map<String, dynamic>? alternative;
  final DateTime addedAt;
  int quantity;
  final double savedAmount;
  final String? note; // AI quality justification for the alternative
  final List<String> coupons; // List of deal/coupon strings from AI
  final bool isPurchased;
  final String? sourceInputId;

  CartItem({
    required this.id,
    required this.name,
    required this.price,
    required this.category,
    this.alternative,
    this.savedAmount = 0.0,
    this.note,
    this.isPurchased = false,
    this.sourceInputId,
    List<String>? coupons,
    int? quantity,
    DateTime? addedAt,
  }) : quantity = quantity ?? 1,
       coupons = coupons ?? [],
       addedAt = addedAt ?? DateTime.now();

  double get total => price * quantity;
  bool get hasDeals => coupons.isNotEmpty;

  CartItem copyWith({
    int? quantity,
    Map<String, dynamic>? alternative,
    double? price,
    double? savedAmount,
    String? note,
    List<String>? coupons,
    bool? isPurchased,
  }) {
    return CartItem(
      id: id,
      name: name,
      price: price ?? this.price,
      category: category,
      alternative: alternative ?? this.alternative,
      savedAmount: savedAmount ?? this.savedAmount,
      note: note ?? this.note,
      coupons: coupons ?? this.coupons,
      isPurchased: isPurchased ?? this.isPurchased,
      sourceInputId: sourceInputId,
      quantity: quantity ?? this.quantity,
      addedAt: addedAt,
    );
  }
}
