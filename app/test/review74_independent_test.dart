// Exact original independent reviewer probes; diagnostic prints are evidence.
// ignore_for_file: avoid_print

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';
import 'g111_multi_lift_engine_test.dart' show Walk,graph;

void main() {
 for(final gap in [false,true]) {
 test('review: wrong floor after confirmed lift gap=$gap',(){
 final w=Walk(graph())..firstLift();
 w.confirm('vExitA',6,text:'L1');
 expect(w.nav.cue.direction,MallDirection.right);
 if(gap){w.now+=const Duration(seconds:6); w.nav.tick(w.now);expect(w.nav.cue.direction,isNull);}
 print('gap=$gap before=${w.nav.cue}, requestedOCR=${w.nav.requiresFloorText}');
 for(int i=0;i<2;i++){w.see('vExitA',6,still:false,aligned:false,text:'L3');print('L3 i=$i ${w.nav.cue} speakable=${w.nav.committedCueCurrentAt(w.nav.cue,w.now)}');}
 expect(w.nav.cue.direction,isNull);
 });
 }
 test('review: wrong floor on no match after arrival',(){
 final f=MallFork();final r=Replay(f)..toFork();
 r.see(f.book.approachViewId,8);
 for(var i=1;i<=2;i++){r.see(f.book.endViewId,12,stationarySample:i.toDouble(),aligned:true);}
 expect(r.navigation.cue.kind,MallCueKind.arrived);
 print('door before=${r.navigation.cue}, requestedOCR=${r.navigation.requiresFloorText}');
 r.see(null,12,stationarySample:3,text:['L9']);
 print('L9 after=${r.navigation.cue}, speakable=${r.navigation.committedCueCurrentAt(r.navigation.cue,r.now)}');
 expect(r.navigation.cue.side,isNull);
 });
 test('review: valid approach following turn then obey wait',(){
 final f=MallFork();final r=Replay(f)..toFork();
 r.see(f.book.approachViewId,8);
 print('approach=${r.navigation.cue}');
 for(int i=0;i<6;i++){r.see(f.book.approachViewId,8,stationarySample:1.0+i);r.navigation.tick(r.now);}
 print('obeyed hold for 6s=${r.navigation.cue}');
 expect(r.navigation.cue.kind,isNot(MallCueKind.lost));
 });
}
