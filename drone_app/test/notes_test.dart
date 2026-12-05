import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/notes.dart';

void main() {
  test('horde message: leader -> state -> follower pop-up once, sender none, late joiner none', () {
    final leader = NoteBoard();
    expect(leader.add('a-1', 'phoneA', 'A73', '  Meet at the north gate ', 100), isTrue);
    expect(leader.add('a-1', 'phoneA', 'A73', 'again', 101), isFalse, reason: 'same id twice');
    expect(leader.add('a-2', 'phoneA', 'A73', '   ', 101), isFalse, reason: 'empty');
    expect(leader.add('a-3', 'phoneA', 'A73', 'x' * 201, 101), isFalse, reason: 'too long');
    // The sender (A73 here) logs it but gets no pop-up of its own message.
    expect(leader.fresh(100, 'phoneA'), [('You', 'Meet at the north gate', false)]);

    // A follower 2 s later: one pop-up, then never again.
    final st = leader.toState(102);
    expect(st.single['age_s'], 2);
    final oppo = NoteBoard()..adopt(st, 500);
    expect(oppo.fresh(500, 'phoneB'), [('A73', 'Meet at the north gate', true)]);
    oppo.adopt(leader.toState(103), 501);
    expect(oppo.fresh(501, 'phoneB'), isEmpty);

    // A phone that joins 5 min later sees it in Events only.
    final late = NoteBoard()..adopt(leader.toState(400), 10);
    expect(late.fresh(10, 'phoneC'), [('A73', 'Meet at the north gate', false)]);

    // Only the last 5 are kept (state stays small).
    for (var i = 0; i < 8; i++) {
      leader.add('b-$i', 'phoneB', 'Oppo', 'm$i', 200.0 + 5 * i);
    }
    expect(leader.notes.length, NoteBoard.keep);
    expect(leader.notes.first['text'], 'm3');

    // One phone can't flood every screen: one message per sender every 3 s.
    expect(leader.add('c-1', 'phoneC', 'J7', 'one', 300), isTrue);
    expect(leader.add('c-2', 'phoneC', 'J7', 'two', 301), isFalse);
    expect(leader.add('d-1', 'phoneD', 'Pi', 'other phone', 301), isTrue);
    expect(leader.add('c-3', 'phoneC', 'J7', 'three', 303.5), isTrue);
  });
}
