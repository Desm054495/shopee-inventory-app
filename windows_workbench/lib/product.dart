import 'dart:convert';
import 'package:csv/csv.dart';

const productCsvHeaders = <String>[
  '商品編號', '品名', '型號', '關鍵詞', '廠牌', '庫存位置',
  '庫存數量', '採購價', '售價', '最低售價', '條碼', '備註',
];
const _aliases = <String, String>{
  'code': '商品編號', 'name': '品名', 'model': '型號', 'keywords': '關鍵詞',
  'brand': '廠牌', 'location': '庫存位置', 'systemQty': '庫存數量',
  'cost': '採購價', 'price': '售價', 'minPrice': '最低售價',
  'barcodes': '條碼', 'note': '備註',
};

class Product {
  Product(this.values, {Map<String, dynamic>? remoteFields})
      : remoteFields = remoteFields ?? <String, dynamic>{};
  final Map<String, String> values;
  final Map<String, dynamic> remoteFields;
  String get code => values['商品編號'] ?? '';
  String get name => values['品名'] ?? '';
  String get display => name.isEmpty ? code : name;
  String get(String field) => values[field] ?? '';
  List<String> toCsvRow() => productCsvHeaders.map(get).toList();

  factory Product.fromApi(Map<String, dynamic> item) {
    String text(String key) => '${item[key] ?? ''}';
    final barcodes = item['barcodes'] is List
        ? (item['barcodes'] as List).map((value) => '$value').join('|')
        : text('barcodes');
    return Product({
      '商品編號': text('code'),
      '品名': text('name'),
      '型號': text('model'),
      '關鍵詞': text('keywords'),
      '廠牌': text('brand'),
      '庫存位置': text('location'),
      '庫存數量': text('systemQty'),
      '採購價': text('cost'),
      '售價': text('price'),
      '最低售價': text('minPrice'),
      '條碼': barcodes,
      '備註': text('note'),
    }, remoteFields: Map<String, dynamic>.from(item));
  }

  Map<String, dynamic> toApi() {
    final result = <String, dynamic>{'code': code.trim(), 'name': name.trim()};
    String text(String field) => get(field).trim();
    double number(String field) => double.tryParse(text(field)) ?? 0;
    final textFields = <String, String>{
      '型號': 'model',
      '關鍵詞': 'keywords',
      '廠牌': 'brand',
      '庫存位置': 'location',
      '備註': 'note',
    };
    for (final entry in textFields.entries) {
      if (values.containsKey(entry.key) || remoteFields.containsKey(entry.value)) {
        result[entry.value] = text(entry.key);
      }
    }
    final numberFields = <String, String>{
      '庫存數量': 'systemQty',
      '採購價': 'cost',
      '售價': 'price',
      '最低售價': 'minPrice',
    };
    for (final entry in numberFields.entries) {
      if (values.containsKey(entry.key) || remoteFields.containsKey(entry.value)) {
        result[entry.value] = number(entry.key);
      }
    }
    if (values.containsKey('條碼') || remoteFields.containsKey('barcodes')) {
      result['barcodes'] = text('條碼').split(RegExp(r'[,，|、;；/\\s]+')).where((value) => value.isNotEmpty).toList();
    }
    return result;
  }

  Map<String, dynamic> editablePatch(String field, String value) {
    switch (field) {
      case '品名': return {'name': value.trim()};
      case '型號': return {'model': value.trim()};
      case '關鍵詞': return {'keywords': value.trim()};
      case '廠牌': return {'brand': value.trim()};
      case '庫存位置': return {'location': value.trim()};
      case '庫存數量': return {'systemQty': double.tryParse(value.trim()) ?? 0};
      case '採購價': return {'cost': double.tryParse(value.trim()) ?? 0};
      case '售價': return {'price': double.tryParse(value.trim()) ?? 0};
      case '最低售價': return {'minPrice': double.tryParse(value.trim()) ?? 0};
      case '條碼': return {'barcodes': value.trim().split(RegExp(r'[,，|、;；/\\s]+')).where((one) => one.isNotEmpty).toList()};
      case '備註': return {'note': value.trim()};
      default: throw ArgumentError('不支援修改欄位：$field');
    }
  }

  Product withPatch(String field, String value) {
    final updated = Map<String, String>.from(values)..[field] = value.trim();
    final remote = Map<String, dynamic>.from(remoteFields)..addAll(editablePatch(field, value));
    return Product(updated, remoteFields: remote);
  }

  factory Product.fromCsvRow(List<dynamic> row, Map<int, String> columns) {
    final values = <String, String>{};
    for (final entry in columns.entries) {
      if (entry.key < row.length) {
        values[entry.value] = '${row[entry.key] ?? ''}'.trim();
      }
    }
    return Product(values);
  }
}


List<Product> parseProductCsv(String content) {
  final normalized = content.startsWith('﻿') ? content.substring(1) : content;
  final rows = CsvToListConverter().convert(normalized);
  if (rows.isEmpty) throw const FormatException('檔案沒有資料列');
  final headers = rows.first.map((value) => '$value'.trim()).toList();
  final columns = <int, String>{};
  for (var i = 0; i < headers.length; i++) {
    final header = headers[i];
    if (productCsvHeaders.contains(header)) {
      columns[i] = header;
    } else if (_aliases.containsKey(header)) {
      columns[i] = _aliases[header]!;
    }
  }
  if (!columns.containsValue('商品編號') || !columns.containsValue('品名')) {
    throw const FormatException('CSV 至少要有「商品編號」與「品名」欄');
  }
  return rows.skip(1)
      .where((row) => row.any((value) => '$value'.trim().isNotEmpty))
      .map((row) => Product.fromCsvRow(row, columns))
      .toList();
}

String encodeProductCsv(List<Product> products) =>
    '﻿${const ListToCsvConverter().convert([
      productCsvHeaders,
      ...products.map((product) => product.toCsvRow()),
    ])}';

List<String> findBarcodeMatches(String text, List<Product> products) {
  final codes = RegExp(r'(?<!\d)\d{8,14}(?!\d)')
      .allMatches(text).map((match) => match.group(0)!).toList();
  return codes.map((code) {
    final matches = products.where((product) => product
        .get('條碼')
        .split(RegExp(r'[,，|、;；\s]+'))
        .contains(code));
    return '$code\t${matches.isEmpty ? '未匹配' : matches.map((p) => '${p.code} ${p.display}').join('、')}';
  }).toList();
}

String encodeAuditEntry(DateTime at, String actor, String action, String detail) =>
    jsonEncode({'at': at.toIso8601String(), 'actor': actor, 'action': action, 'detail': detail});

