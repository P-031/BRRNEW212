class ProductionYearModel {
  const ProductionYearModel({
    required this.id,
    required this.name,
    required this.active,
  });

  final String id;
  final String name;
  final bool active;

  factory ProductionYearModel.fromJson(Map<String, dynamic> json) {
    final flag = '${json['setActive'] ?? ''}'.toUpperCase();
    return ProductionYearModel(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? json['code'] ?? ''}',
      active: flag == 'Y' || flag == '1',
    );
  }
}
