enum DealType { discount, bogo, percentage }

enum AltType { brandSwap, sale }

class CartItemAltOption {
  final AltType type;
  final String name;
  final double price;
  final double originalPrice;
  final double savings;
  final String? note; // AI note for brand swaps
  final StoreDeal? deal; // store deal for sale alternatives

  CartItemAltOption({
    required this.type,
    required this.name,
    required this.price,
    required this.originalPrice,
    required this.savings,
    this.note,
    this.deal,
  });
}

class StoreDeal {
  final String id;
  final String storeId;
  final String itemName; // product name this deal matches (lowercase for comparison)
  final String description; // deal description WITHOUT store name (e.g. "Buy 1 Get 1 Free")
  final DealType type;
  final double? salePrice;
  final double? originalPrice;
  final int minQty; // minimum quantity for BOGO-type deals
  final double discountPercent; // for percentage deals

  StoreDeal({
    required this.id,
    required this.storeId,
    required this.itemName,
    required this.description,
    required this.type,
    this.salePrice,
    this.originalPrice,
    this.minQty = 1,
    this.discountPercent = 0,
  });

  /// Effective price per unit after applying the deal
  double get effectiveUnitPrice {
    switch (type) {
      case DealType.bogo:
        if (minQty > 1 && salePrice != null) {
          return salePrice! / minQty;
        }
        return salePrice ?? originalPrice ?? 0;
      case DealType.discount:
        return salePrice ?? originalPrice ?? 0;
      case DealType.percentage:
        final base = originalPrice ?? salePrice ?? 0;
        return base * (1 - discountPercent / 100);
    }
  }

  /// Savings per unit compared to original price
  double get savingsPerUnit {
    final orig = originalPrice ?? salePrice ?? 0;
    return orig - effectiveUnitPrice;
  }

  /// Total savings for given quantity
  double totalSavings(int qty) => savingsPerUnit * qty;

  /// Whether this deal requires multiple quantity (BOGO)
  bool get isMultiQty => type == DealType.bogo && minQty > 1;

  @override
  String toString() => description;
}
