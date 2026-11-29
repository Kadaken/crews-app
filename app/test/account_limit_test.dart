// Your account's limit is not the agent's answer, and the client writes it
// into the same place. Measured in one CodeOp chat: the same message was
// re-sent four times in a row against it, because nothing said it was a wall.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the real message from that chat is recognised', () {
    const real =
        "You've hit your session limit · resets 11:30pm "
        "(America/New_York)";
    expect(accountLimitNotice(real), real);
  });

  test('other shapes of the same wall are recognised', () {
    for (final text in const [
      'Usage limit reached. Try again later.',
      'You have reached your monthly quota.',
      'Rate limit reached for this model.',
      'Out of credits.',
    ]) {
      expect(accountLimitNotice(text).isNotEmpty, isTrue, reason: text);
    }
  });

  test('an ordinary answer is left alone', () {
    expect(accountLimitNotice('Done. Both packages built.'), '');
    expect(accountLimitNotice(''), '');
    // A long reply that happens to discuss limits is not the wall itself.
    expect(
      accountLimitNotice('I looked at how the session limit works. ' * 40),
      '',
    );
  });

  test('the advice names when it resets, so it is not re-sent into it', () {
    const real =
        "You've hit your session limit · resets 11:30pm "
        "(America/New_York)";
    final advice = accountLimitAdvice(accountLimitNotice(real));
    expect(advice.contains('11:30pm'), isTrue);
    expect(advice.contains('not the agent answering'), isTrue);
  });

  test('no reset time still warns rather than saying nothing', () {
    final advice = accountLimitAdvice('Out of credits.');
    expect(advice.contains('same wall'), isTrue);
  });
}
