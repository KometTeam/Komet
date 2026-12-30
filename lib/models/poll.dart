import 'package:flutter/foundation.dart' show listEquals;

abstract final class PollSettings {
  static const int anonymous = 0x1;
  static const int multiple = 0x2;
  static const int canChangeAnswer = 0x4;
  static const int closed = 0x8;
}

class PollVote {
  final int userId;
  final int? timestamp;

  const PollVote({required this.userId, this.timestamp});

  @override
  bool operator ==(Object other) =>
      other is PollVote &&
      other.userId == userId &&
      other.timestamp == timestamp;

  @override
  int get hashCode => Object.hash(userId, timestamp);
}

// #***! вариант ответа плюс результаты
class PollAnswer {
  final int answerId;
  final String text;
  final int voteCount;
  final double rate;
  final List<PollVote> voters;
  final bool mine;

  const PollAnswer({
    required this.answerId,
    required this.text,
    this.voteCount = 0,
    this.rate = 0,
    this.voters = const [],
    this.mine = false,
  });

  List<int> get votes => [for (final v in voters) v.userId];

  @override
  bool operator ==(Object other) =>
      other is PollAnswer &&
      other.answerId == answerId &&
      other.text == text &&
      other.voteCount == voteCount &&
      other.rate == rate &&
      other.mine == mine &&
      listEquals(other.voters, voters);

  @override
  int get hashCode => Object.hash(
    answerId,
    text,
    voteCount,
    rate,
    mine,
    Object.hashAll(voters),
  );
}

// #***! опрос, результаты приходят отдельно и обновляются пушами
class Poll {
  final int pollId;
  final String title;
  final int settings;
  final int version;
  final int total;
  final List<PollAnswer> answers;
  final List<int> voterPreviewIds;

  const Poll({
    required this.pollId,
    required this.title,
    this.settings = 0,
    this.version = 0,
    this.total = 0,
    this.answers = const [],
    this.voterPreviewIds = const [],
  });

  @override
  bool operator ==(Object other) =>
      other is Poll &&
      other.pollId == pollId &&
      other.title == title &&
      other.settings == settings &&
      other.version == version &&
      other.total == total &&
      listEquals(other.answers, answers) &&
      listEquals(other.voterPreviewIds, voterPreviewIds);

  @override
  int get hashCode => Object.hash(
    pollId,
    title,
    settings,
    version,
    total,
    Object.hashAll(answers),
    Object.hashAll(voterPreviewIds),
  );

  bool get isAnonymous => settings & PollSettings.anonymous != 0;

  bool get isMultiple => settings & PollSettings.multiple != 0;

  bool get isClosed => settings & PollSettings.closed != 0;

  Poll withSettings(int value) => Poll(
    pollId: pollId,
    title: title,
    settings: value,
    version: version,
    total: total,
    answers: answers,
    voterPreviewIds: voterPreviewIds,
  );

  // #***! проголосовали, показываем результаты
  bool get hasMyVote => answers.any((a) => a.mine);

  bool votedBy(int userId) =>
      answers.any((a) => a.mine || a.votes.contains(userId));

  // #***! голоса то списком id то объектами
  static List<PollVote> _parseVoters(dynamic votes) {
    if (votes is! List) return const [];
    final voters = <PollVote>[];
    for (final v in votes) {
      if (v is int) {
        voters.add(PollVote(userId: v));
      } else if (v is Map && v['userId'] is int) {
        voters.add(
          PollVote(
            userId: v['userId'] as int,
            timestamp: (v['timestamp'] as num?)?.toInt(),
          ),
        );
      }
    }
    return voters;
  }

  // #***! пуш с результатами, тексты свои цифры новые
  Poll withStateMap(Map<dynamic, dynamic> stateMap) {
    return _buildFromState(
      pollId: pollId,
      title: title,
      settings: settings,
      version: version,
      answerIdsAndTexts: [for (final a in answers) (a.answerId, a.text)],
      stateMap: stateMap,
    );
  }

  // #***! полный разбор опроса
  factory Poll.fromServerMap(Map<dynamic, dynamic> map) {
    final state = map['state'];
    final stateMap = state is Map ? state : const {};

    final answerIdsAndTexts = <(int, String)>[];
    final rawAnswers = map['answers'];
    if (rawAnswers is List) {
      for (final a in rawAnswers) {
        if (a is! Map) continue;
        answerIdsAndTexts.add((
          a['answerId'] as int? ?? 0,
          a['text']?.toString() ?? '',
        ));
      }
    }

    return _buildFromState(
      pollId: map['pollId'] as int? ?? 0,
      title: map['title']?.toString() ?? '',
      settings: map['settings'] as int? ?? 0,
      version: map['version'] as int? ?? 0,
      answerIdsAndTexts: answerIdsAndTexts,
      stateMap: stateMap,
    );
  }

  // #***! тексты из одного места цифры из state, склейка по answerId
  static Poll _buildFromState({
    required int pollId,
    required String title,
    required int settings,
    required int version,
    required List<(int, String)> answerIdsAndTexts,
    required Map<dynamic, dynamic> stateMap,
  }) {
    final resultsById = <int, Map>{};
    final result = stateMap['result'];
    if (result is List) {
      for (final r in result) {
        if (r is Map && r['answerId'] is int) {
          resultsById[r['answerId'] as int] = r;
        }
      }
    }

    final answers = <PollAnswer>[];
    for (final (id, text) in answerIdsAndTexts) {
      final res = resultsById[id];
      answers.add(
        PollAnswer(
          answerId: id,
          text: text,
          voteCount: (res?['voteCount'] as num?)?.toInt() ?? 0,
          rate: (res?['rate'] as num?)?.toDouble() ?? 0,
          voters: _parseVoters(res?['votes']),
          mine: ((res?['options'] as num?)?.toInt() ?? 0) & 0x1 != 0,
        ),
      );
    }

    return Poll(
      pollId: pollId,
      title: title,
      settings: settings,
      version: version,
      total: (stateMap['total'] as num?)?.toInt() ?? 0,
      answers: answers,
      voterPreviewIds:
          (stateMap['voterPreviewIds'] as List?)?.whereType<int>().toList() ??
          const [],
    );
  }
}
