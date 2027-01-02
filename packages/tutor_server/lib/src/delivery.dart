/// How a message of the learner came: when, and from what device.
///
/// On a phone the tutor reads past typos, takes a few words as an answer and
/// asks one short question. No device is the desktop.
library;

import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/store.dart';

const _phoneNote =
    'device: phone - the learner is typing on a phone this turn: rule 13 '
    'applies';

/// Where he types.
enum Device {
  /// On the PC.
  desktop,

  /// On the phone.
  phone;

  /// The one that the client names; a [FormatException] for an unknown one.
  factory of(Object? name) => name == null
      ? desktop
      : values.where((one) => one.name == name).firstOrNull ??
            (throw const FormatException(
              "device must be one of ['desktop', 'phone']",
            ));

  /// What the tutor is told of it with each message.
  List<String> get notes => switch (this) {
    desktop => const [],
    phone => const [_phoneNote],
  };
}

/// When he pressed Send first, when the relay had the message, and where.
class Delivery {
  /// Without times it is now.
  const new({this.sentAt, this.receivedAt, this.device = .desktop});

  /// The first press of Send, in seconds.
  final double? sentAt;

  /// The time of the relay, in seconds.
  final double? receivedAt;

  /// Where he typed.
  final Device device;

  /// When he acted, if it is [now].
  double learnerAt(double now) => replyTime(receivedAt ?? now, sentAt);
}

/// The message of the page for his [text]; only one of a phone has a mark.
Json learnerMessage(String text, {required bool isPhone}) => {
  'role': 'learner',
  'text': text,
  if (isPhone) 'device': Device.phone.name,
};
