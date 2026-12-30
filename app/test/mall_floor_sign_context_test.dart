import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_floor_evidence.dart';

import 'support/mall_fixture.dart';

void main() {
  final denials = <String, List<String>>{
    'quantity / unit': ['500 G'],
    'weight split across OCR observations': ['500', 'G'],
    'weight split inside one observation': ['500\nG'],
    'unit before quantity': ['G', '500'],
    'brand': ['G STAR RAW'],
    'shop reference': ['SHOP G 12'],
    'shop reference split': ['SHOP', 'G', '12'],
    'price': [r'HK$180', 'G'],
    'telephone': ['電話 2345 6789', 'G'],
    'other location': ['請往地下付款'],
    'fullwidth shop': ['ＳＨＯＰ　Ｇ　１２'],
    'mixed floors': ['G/F', 'L9'],
    'mixed fullwidth floors': ['Ｇ／Ｆ', 'Ｌ９'],
    'mixed floors one line': ['地下 L9'],
    'empty frame': [],
  };
  for (final entry in denials.entries) {
    test('no ground-floor proof from ${entry.key}', () {
      expect(MallFloorEvidence.reads('地下', entry.value), isFalse);
    });
  }
  for (final text in [
    ['請往 L7 付款'],
    ['舖號 L7 03'],
    ['L7 特價優惠'],
    ['請往', 'L7', '付款'],
    ['Ｌ７　特價優惠'],
    ['L7', '03'],
    ['7'],
    ['9999 0000'],
    ['7 樓 買一送一'],
    ['樓層按鈕 L7'],
  ]) {
    test('no proof of L7 from ${text.join("|")}', () {
      expect(MallFloorEvidence.reads('L7', text), isFalse);
    });
  }
  for (final text in [
    ['G'],
    ['GF'],
    ['G/F'],
    ['地下'],
    ['Ground Floor'],
    ['Ｇ／Ｆ'],
    ['G/F', '地下'],
    ['G/F 地下'],
    ['G/F', 'A出口'],
  ]) {
    test('a complete ground floor label: ${text.join("|")}', () {
      expect(MallFloorEvidence.reads('地下', text), isTrue);
    });
  }
  for (final text in [
    ['L7'],
    ['Ｌ７'],
    ['7樓'],
    ['七樓'],
    ['Level 7'],
    ['7/F'],
    ['L7', '七樓'],
    ['L7', 'A出口'],
    ['L7', 'EXIT B'],
    ['Current floor: L7', 'A出口'],
    ['目前樓層：L7'],
  ]) {
    test('a complete L7 label: ${text.join("|")}', () {
      expect(MallFloorEvidence.reads('L7', text), isTrue);
    });
  }
  test('an exit name is context, never a floor witness', () {
    expect(MallFloorEvidence.reads('L7', ['A出口']), isFalse);
    expect(MallFloorEvidence.reads('地下', ['A出口', '500', 'G']), isFalse);
  });
  test(
    'configured customary labels, not arbitrary names, may match exactly',
    () {
      expect(MallFloorEvidence.reads('上層', ['上層']), isTrue);
      expect(MallFloorEvidence.reads('UG', ['UG']), isTrue);
      expect(MallFloorEvidence.reads('17', ['17']), isFalse);
      expect(MallFloorEvidence.reads('SHOP G 12', ['SHOP G 12']), isFalse);
      expect(MallFloorEvidence.sameFloorLabel('自訂層名', '自訂層名'), isTrue);
    },
  );
  test('a floor reference can veto without providing positive authority', () {
    final map = MallFork().map;
    expect(MallFloorEvidence.conflicts(map, 'g', ['請往 L9 付款']), isTrue);
    expect(MallFloorEvidence.conflicts(map, 'g', ['地下', 'Ｌ９']), isTrue);
    expect(MallFloorEvidence.conflicts(map, 'g', ['Ｇ／Ｆ', '請往Ｌ９付款']), isTrue);
    expect(MallFloorEvidence.reads('L9', ['請往 L9 付款']), isFalse);
  });
}
