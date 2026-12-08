import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/cart_item.dart';
import '../models/grocery_input_item.dart';
import '../models/purchase_history.dart';
import '../models/store.dart';
import '../models/store_deal.dart';
import '../services/openai_service.dart';
import '../theme/app_theme.dart';

class CartProvider with ChangeNotifier {
  static const String _baseUrl =
      'https://smart-grocery-budgeting-app.onrender.com';
  double _monthlyBudget = 0.0;
  double _shoppingBudget = 0.0;

  // ─── Current Store & Store Deals ───────────────────────────────────────────
  Store? _currentStore;
  List<StoreDeal> _allStoreDeals = [];

  // ─── Grocery Input List (user's raw typed list, pre-analysis) ───────────────
  final List<GroceryInputItem> _groceryList = [];

  // ─── Analyzed Cart Items (populated after AI analysis) ──────────────────────
  List<CartItem> _items = [];

  bool _isAnalyzing = false;
  final List<PurchaseHistory> _history = [];

  // ─── Alert tracking (each fires only once per session) ──────────────────────
  bool _alert50Shown = false;
  bool _alert80Shown = false;
  bool _alert100Shown = false;
  bool _notificationsEnabled = true;

  CartProvider() {
    _loadPreferences();
  }

  // ─── Getters ─────────────────────────────────────────────────────────────────
  double get monthlyBudget => _monthlyBudget;
  double get shoppingBudget => _shoppingBudget;

  // ─── Current Store ─────────────────────────────────────────────────────────
  Store? get currentStore => _currentStore;

  /// Deals filtered by the currently selected store
  List<StoreDeal> get currentStoreDeals => _allStoreDeals
      .where((d) => d.storeId == _currentStore?.id)
      .toList();

  /// All available deals (for admin/internal use)
  List<StoreDeal> get allStoreDeals => List.unmodifiable(_allStoreDeals);

  /// Number of deals for the current store
  int get storeDealCount => currentStoreDeals.length;

  // Backward-compatible alias: budgetLimit is the shopping (trip) budget
  double get budgetLimit => _shoppingBudget;
  double get totalSpent =>
      _items.where((i) => i.isPurchased).fold(0.0, (sum, i) => sum + i.total);
  double get plannedTotal =>
      _items.where((i) => !i.isPurchased).fold(0.0, (sum, i) => sum + i.total);
  int get purchasedItemCount => _items.where((i) => i.isPurchased).length;
  double get remaining => _shoppingBudget - totalSpent;
  double get progressPercent =>
      _shoppingBudget > 0 ? (totalSpent / _shoppingBudget).clamp(0.0, 1.0) : 0.0;
  List<CartItem> get items => List.unmodifiable(_items);
  List<GroceryInputItem> get groceryList => List.unmodifiable(_groceryList);
  bool get isAnalyzing => _isAnalyzing;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get isOverBudget => remaining < 0;
  bool get isNearLimit =>
      _shoppingBudget > 0 && progressPercent >= 0.8 && !isOverBudget;
  int get totalItems => _items.fold(0, (sum, i) => sum + i.quantity);
  List<PurchaseHistory> get history => List.unmodifiable(_history);
  bool get hasGroceryItems => _groceryList.isNotEmpty;
  bool get hasAnalyzedItems => _items.isNotEmpty;

  int get couponCount => _items.where((i) => i.coupons.isNotEmpty).length;

  int get alternativeCount => _items.where((i) => i.alternative != null).length;

  double get totalSavedByAI {
    double saved = 0;
    for (final item in _items) {
      if (item.isPurchased) saved += item.savedAmount * item.quantity;
    }
    return saved;
  }

  Map<String, double> get spendingByCategory {
    final map = <String, double>{};
    for (final item in _items.where((i) => i.isPurchased)) {
      map[item.category] = (map[item.category] ?? 0) + item.total;
    }
    return map;
  }

  // ─── Persistence ──────────────────────────────────────────────────────────────
  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    _monthlyBudget = prefs.getDouble('monthly_budget') ?? 0.0;
    _shoppingBudget = prefs.getDouble('shopping_budget') ?? 0.0;

    // Clamp shopping budget if it exceeds monthly budget
    if (_monthlyBudget > 0 && _shoppingBudget > _monthlyBudget) {
      _shoppingBudget = _monthlyBudget;
    }
    _notificationsEnabled =
        prefs.getBool('budget_notifications_enabled') ?? true;

    // Restore current store
    final storeId = prefs.getString('current_store_id');
    final storeName = prefs.getString('current_store_name');
    if (storeId != null && storeName != null && storeId.isNotEmpty) {
      _currentStore = Store(id: storeId, name: storeName);
    }

    // Load sample store deals (in production, these come from a backend API)
    _loadSampleDeals();
    notifyListeners();
  }

  /// Sample deal catalog for the single store. In production, these come from a backend API.
  void _loadSampleDeals() {
    _allStoreDeals = [
      StoreDeal(
        id: 'deal_rice_bogo',
        storeId: 'store_main',
        itemName: 'Rice 5kg',
        description: 'Buy 1 Get 1 Free',
        type: DealType.bogo,
        salePrice: 150.0,
        originalPrice: 300.0,
        minQty: 2,
      ),
      StoreDeal(
        id: 'deal_chicken',
        storeId: 'store_main',
        itemName: 'Chicken',
        description: 'Buy 2 Get 1 Free',
        type: DealType.bogo,
        salePrice: 450.0,
        originalPrice: 600.0,
        minQty: 3,
      ),
      StoreDeal(
        id: 'deal_oil',
        storeId: 'store_main',
        itemName: 'Cooking Oil',
        description: '₱15 off',
        type: DealType.discount,
        salePrice: 135.0,
        originalPrice: 150.0,
      ),
      StoreDeal(
        id: 'deal_eggs',
        storeId: 'store_main',
        itemName: 'Eggs (12)',
        description: '₱10 off',
        type: DealType.discount,
        salePrice: 90.0,
        originalPrice: 100.0,
      ),
      StoreDeal(
        id: 'deal_milk',
        storeId: 'store_main',
        itemName: 'Milk',
        description: '₱5 off',
        type: DealType.discount,
        salePrice: 85.0,
        originalPrice: 90.0,
      ),
      StoreDeal(
        id: 'deal_bread',
        storeId: 'store_main',
        itemName: 'Bread',
        description: 'Buy 1 Get 1 50% off',
        type: DealType.bogo,
        salePrice: 120.0,
        originalPrice: 180.0,
        minQty: 2,
      ),
    ];
  }

  void setNotificationsEnabled(bool enabled) async {
    _notificationsEnabled = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('budget_notifications_enabled', enabled);
  }

  /// Set the monthly budget. Clamps shopping budget if it exceeds the new monthly.
  Future<void> setMonthlyBudget(double limit) async {
    _monthlyBudget = limit;

    // Clamp shopping budget if it now exceeds monthly
    if (_monthlyBudget > 0 && _shoppingBudget > _monthlyBudget) {
      _shoppingBudget = _monthlyBudget;
    }
    // If monthly is 0, shopping budget must be 0 too
    if (_monthlyBudget == 0) {
      _shoppingBudget = 0;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('monthly_budget', _monthlyBudget);
    await prefs.setDouble('shopping_budget', _shoppingBudget);
    notifyListeners();
  }

  /// Set the shopping (trip) budget. Capped by monthly budget.
  Future<void> setShoppingBudget(double limit) async {
    double clamped = limit;
    if (_monthlyBudget > 0 && clamped > _monthlyBudget) {
      clamped = _monthlyBudget;
    }
    _shoppingBudget = clamped;

    // Reset alert flags when budget is changed
    _alert50Shown = false;
    _alert80Shown = false;
    _alert100Shown = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('shopping_budget', _shoppingBudget);
    notifyListeners();
  }

  // Backward-compatible alias
  Future<void> setBudget(double limit) async => setShoppingBudget(limit);

  // ─── Current Store ─────────────────────────────────────────────────────────
  Future<void> setCurrentStore(Store store) async {
    _currentStore = store;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('current_store_id', store.id);
    await prefs.setString('current_store_name', store.name);
    notifyListeners();
  }

  /// Replace the full deal catalog. Deals are filtered by storeId at read time.
  void setStoreDeals(List<StoreDeal> deals) {
    _allStoreDeals = List.from(deals);
    notifyListeners();
  }

  /// Generate all alternative options for a cart item:
  /// brand swap (from AI) + sale (from current store deals).
  /// Returns options sorted by biggest savings, deduplicated (one per item).
  List<CartItemAltOption> getAlternativesForItem(CartItem item) {
    final options = <CartItemAltOption>[];

    // ─── Brand swap from AI ──────────────────────────────────────────
    if (item.alternative != null) {
      final altPrice = (item.alternative!['price'] as num).toDouble();
      final savings = item.price - altPrice;
      if (savings > 0) {
        options.add(CartItemAltOption(
          type: AltType.brandSwap,
          name: item.alternative!['name'] as String,
          price: altPrice,
          originalPrice: item.price,
          savings: savings,
          note: item.note,
        ));
      }
    }

    // ─── Sale from current store deals ───────────────────────────────
    if (_currentStore != null) {
      final matchingDeals = _allStoreDeals.where((d) =>
          d.storeId == _currentStore!.id &&
          d.itemName.toLowerCase().trim() == item.name.toLowerCase().trim(),
      ).toList();

      for (final deal in matchingDeals) {
        final savings = deal.savingsPerUnit;
        if (savings > 0) {
          options.add(CartItemAltOption(
            type: AltType.sale,
            name: '${item.name} · ${deal.description}',
            price: deal.effectiveUnitPrice,
            originalPrice: item.price,
            savings: savings,
            deal: deal,
          ));
        }
      }
    }

    // Sort by biggest savings first
    options.sort((a, b) => b.savings.compareTo(a.savings));

    // Deduplicate: if multiple options for same item, keep only the top (biggest savings)
    // Since we return per-item, this is already handled by the caller taking options.first
    return options;
  }

  /// Apply a sale deal to a cart item (updates price + adds coupon, keeps product name).
  void applySaleToItem(String itemId, StoreDeal deal) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    final item = _items[idx];
    _items[idx] = item.copyWith(
      price: deal.effectiveUnitPrice,
      coupons: [
        ...item.coupons,
        'SALE: ${deal.description} @ ${_currentStore?.name ?? 'store'}',
      ],
      savedAmount: deal.savingsPerUnit,
    );
    notifyListeners();
  }

  // ─── Grocery Input List Operations ───────────────────────────────────────────
  void addGroceryItem(
    String name, {
    int quantity = 1,
    double? estimatedPrice,
    String? barcode,
    String? brand,
    String? productSize,
  }) {
    if (name.trim().isEmpty) return;
    final normalizedSize = productSize?.trim().toLowerCase() ?? '';
    final normalizedBrand = brand?.trim().toLowerCase() ?? '';
    // Different package sizes and brands are separate products.
    final exists = _groceryList.any(
      (i) =>
          i.name.toLowerCase() == name.trim().toLowerCase() &&
          (i.productSize?.trim().toLowerCase() ?? '') == normalizedSize &&
          (i.brand?.trim().toLowerCase() ?? '') == normalizedBrand,
    );
    if (exists) return;

    _groceryList.add(
      GroceryInputItem(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: name.trim(),
        quantity: quantity,
        estimatedPrice: estimatedPrice,
        barcode: barcode,
        brand: brand,
        productSize: productSize,
      ),
    );
    notifyListeners();
  }

  void removeGroceryItem(String id) {
    _groceryList.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  void updateGroceryItem(
    String id, {
    String? name,
    int? quantity,
    double? estimatedPrice,
    String? barcode,
    String? brand,
    String? productSize,
  }) {
    final idx = _groceryList.indexWhere((i) => i.id == id);
    if (idx < 0) return;
    final item = _groceryList[idx];
    if (name != null) item.name = name;
    if (quantity != null) item.quantity = quantity;
    if (estimatedPrice != null) item.estimatedPrice = estimatedPrice;
    if (barcode != null) item.barcode = barcode;
    if (brand != null) item.brand = brand;
    if (productSize != null) item.productSize = productSize;
    notifyListeners();
  }

  void clearGroceryList() {
    _groceryList.clear();
    notifyListeners();
  }

  // ─── AI Batch Analysis ────────────────────────────────────────────────────────
  Future<void> analyzeList() async {
    if (_groceryList.isEmpty || _isAnalyzing) return;

    _isAnalyzing = true;
    notifyListeners();

    Map<String, Map<String, dynamic>>? dbGroundingData;
    try {
      final namesToSearch = _groceryList.map((item) => item.name).toList();
      final response = await http.post(
        Uri.parse('$_baseUrl/api/products/search-batch'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'names': namesToSearch}),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> rawMap = json.decode(response.body);
        dbGroundingData = {};
        rawMap.forEach((key, value) {
          if (value != null) {
            dbGroundingData![key.toLowerCase().trim()] =
                Map<String, dynamic>.from(value);
          }
        });
        debugPrint(
          '[Grounding] Successfully matched ${dbGroundingData.length} items from database.',
        );
      } else {
        debugPrint(
          '[Grounding] Failed to load grounding data: ${response.statusCode}',
        );
      }
    } catch (e) {
      debugPrint(
        '[Grounding] Network/DB search error, proceeding with AI-only: $e',
      );
    }

    try {
      final results = await AIService.analyzeGroceryList(
        _groceryList,
        dbGroundingData: dbGroundingData,
      );

      final purchasedItems = _items.where((item) => item.isPurchased).toList();
      final purchasedByInputId = {
        for (final item in purchasedItems)
          if (item.isPurchased && item.sourceInputId != null)
            item.sourceInputId!: item,
      };
      _items = [...purchasedItems];

      for (int i = 0; i < results.length && i < _groceryList.length; i++) {
        final r = results[i];
        final input = _groceryList[i];
        final purchased = purchasedByInputId[input.id];
        if (purchased != null) {
          continue;
        }

        final double price =
            input.estimatedPrice ?? (r['price'] as num?)?.toDouble() ?? 50.0;
        final String category = r['category'] as String? ?? 'General';
        final Map<String, dynamic>? alt =
            r['alternative'] as Map<String, dynamic>?;
        final String note = r['note'] as String? ?? '';
        final List<String> coupons = List<String>.from(
          (r['coupons'] as List?)?.cast<String>() ?? [],
        );

        _items.add(
          CartItem(
            id: '${DateTime.now().millisecondsSinceEpoch}_$i',
            name: r['name'] as String? ?? input.name,
            price: price,
            category: category,
            alternative: alt,
            note: note.isNotEmpty ? note : null,
            coupons: coupons,
            quantity: input.quantity,
            sourceInputId: input.id,
          ),
        );
      }

      _checkBudgetAlerts();
    } catch (e) {
      debugPrint('CartProvider.analyzeList error: $e');
    } finally {
      _isAnalyzing = false;
      notifyListeners();
    }
  }

  // ─── Cart Item Operations ─────────────────────────────────────────────────────
  void removeItem(String id) {
    _items.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  void updateQuantity(String id, int quantity) {
    if (quantity <= 0) {
      removeItem(id);
      return;
    }
    final idx = _items.indexWhere((i) => i.id == id);
    if (idx >= 0) {
      _items[idx] = _items[idx].copyWith(quantity: quantity);
      _checkBudgetAlerts();
      notifyListeners();
    }
  }

  void setPurchased(String id, bool purchased) {
    final idx = _items.indexWhere((i) => i.id == id);
    if (idx < 0 || _items[idx].isPurchased == purchased) return;
    _items[idx] = _items[idx].copyWith(isPurchased: purchased);
    _checkBudgetAlerts();
    notifyListeners();
  }

  void acceptSwap(String id) {
    final idx = _items.indexWhere((i) => i.id == id);
    if (idx >= 0 &&
        !_items[idx].isPurchased &&
        _items[idx].alternative != null) {
      final original = _items[idx];
      final alt = original.alternative!;
      final altPrice = (alt['price'] as num).toDouble();

      _items[idx] = CartItem(
        id: original.id,
        name: alt['name'] as String,
        price: altPrice,
        category: original.category,
        alternative: null,
        savedAmount: (original.price - altPrice > 0)
            ? (original.price - altPrice)
            : 0.0,
        note: null,
        coupons: original.coupons,
        quantity: original.quantity,
        addedAt: original.addedAt,
        isPurchased: original.isPurchased,
        sourceInputId: original.sourceInputId,
      );
      notifyListeners();
    }
  }

  // ─── Checkout ──────────────────────────────────────────────────────────────────
  Future<void> clearCart() async {
    if (purchasedItemCount == 0) return;
    final now = DateTime.now();
    final purchasedItems = _items.where((i) => i.isPurchased).toList();

    // Derive store name from the most common promo store in the cart
    final storeNames = purchasedItems
        .expand((i) => i.coupons)
        .where((c) => c.contains('@'))
        .map((c) => c.split('@').last.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final storeName = storeNames.isNotEmpty
        ? storeNames
              .fold<Map<String, int>>({}, (map, s) {
                map[s] = (map[s] ?? 0) + 1;
                return map;
              })
              .entries
              .reduce((a, b) => a.value >= b.value ? a : b)
              .key
        : 'Grocery Store';

    final newHistoryItem = PurchaseHistory(
      id: now.millisecondsSinceEpoch.toString(),
      date: '${_monthName(now.month)} ${now.day}, ${now.year}',
      storeName: storeName,
      items: purchasedItems
          .map(
            (i) => HistoryItem(
              name: i.name,
              price: i.price,
              quantity: i.quantity,
              category: i.category,
            ),
          )
          .toList(),
      totalSpent: totalSpent,
      budgetLimit: _shoppingBudget,
      totalSaved: totalSavedByAI,
    );

    _history.insert(0, newHistoryItem);

    // Save to MongoDB Cloud Database via Node.js backend
    try {
      final url = Uri.parse('$_baseUrl/api/trips');
      await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'totalSpent': totalSpent,
          'totalSaved': totalSavedByAI,
          'items': purchasedItems
              .map(
                (i) => {
                  'name': i.name,
                  'price': i.price,
                  'quantity': i.quantity,
                  'isAiSwapped': i.savedAmount > 0,
                },
              )
              .toList(),
        }),
      );
      debugPrint('[MongoDB] Checkout Trip successfully saved to Cloud!');
    } catch (e) {
      debugPrint('[MongoDB] Error saving trip: $e');
    }

    _items = [];
    _groceryList.clear();
    // Reset alerts for new session
    _alert50Shown = false;
    _alert80Shown = false;
    _alert100Shown = false;
    notifyListeners();
  }

  // ─── Budget Alert System ─────────────────────────────────────────────────────
  void _checkBudgetAlerts() {
    if (_shoppingBudget <= 0 || !_notificationsEnabled) return;

    final pct = progressPercent;

    if (pct >= 1.0 && !_alert100Shown) {
      _alert100Shown = true;
      _alert80Shown = true;
      _alert50Shown = true;
      _showOverBudgetAlert();
    } else if (pct >= 0.8 && !_alert80Shown) {
      _alert80Shown = true;
      _alert50Shown = true;
      _showThresholdSnackbar(
        '⚠️ 80% of budget used',
        'Only ₱${remaining.toStringAsFixed(2)} remaining.',
        const Color(0xFFF59E0B),
      );
    } else if (pct >= 0.5 && !_alert50Shown) {
      _alert50Shown = true;
      _showThresholdSnackbar(
        '💡 Halfway through your budget',
        '₱${remaining.toStringAsFixed(2)} remaining. Consider alternatives!',
        AppColors.info,
      );
    }
  }

  void _showThresholdSnackbar(String title, String subtitle, Color color) {
    final context = navigatorKey.currentContext;
    if (context == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: color,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          content: Row(
            children: [
              const Icon(
                Icons.notifications_active_rounded,
                color: Colors.white,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    });
  }

  void _showOverBudgetAlert() {
    final context = navigatorKey.currentContext;
    if (context == null) return;

    final overBudget = totalSpent - budgetLimit;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          contentPadding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFEF4444),
                  size: 48,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Budget Limit Reached!',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                overBudget > 0
                    ? 'You are over budget by ₱${overBudget.toStringAsFixed(2)}. Review your purchases or adjust your budget.'
                    : 'You have used your full budget. Review your purchases before adding more items.',
                style: const TextStyle(color: Colors.white70, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF334155)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Got it',
                        style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showBudgetDialogFromAlert(context);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEF4444),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Adjust Budget',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    });
  }

  void _showBudgetDialogFromAlert(BuildContext context) {
    final controller = TextEditingController(
      text: budgetLimit > 0 ? budgetLimit.toStringAsFixed(0) : '',
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(
              Icons.account_balance_wallet_rounded,
              color: Color(0xFF10B981),
              size: 22,
            ),
            SizedBox(width: 10),
            Text(
              'Adjust Budget',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Set a new shopping budget for this trip.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              autofocus: true,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
              decoration: const InputDecoration(
                hintText: '0.00',
                prefixText: '₱ ',
                prefixStyle: TextStyle(
                  color: Color(0xFF10B981),
                  fontWeight: FontWeight.bold,
                  fontSize: 22,
                ),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.white30),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF10B981)),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              final budget = double.tryParse(controller.text) ?? 0;
              if (budget > 0) {
                setBudget(budget);
                Navigator.pop(ctx);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Save Budget',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────────
  String _monthName(int m) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[m - 1];
  }
}
