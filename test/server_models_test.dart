import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/auth/server_models.dart';

void main() {
  group('server_models 边界 JSON 容错', () {
    test('公告/致谢/关于配置对错误字段类型回退默认值', () {
      final announcement = Announcement.fromJson(const {
        'id': 1,
        'title': null,
        'content': 2,
        'type': null,
        'actionUrl': 3,
      });
      expect(announcement.id, '1');
      expect(announcement.title, '');
      expect(announcement.content, '2');
      expect(announcement.type, 'info');
      expect(announcement.actionUrl, '3');

      final ack = AcknowledgementItem.fromJson(const {'name': 7, 'url': null});
      expect(ack.name, '7');
      expect(ack.url, '');

      final about = AboutConfig.fromJson(const {
        'officialSiteUrl': 10,
        'updateEnabled': 'no',
        'referenceProjects': [
          {'name': 'p'},
          'bad',
          null,
        ],
        'acknowledgements': 'not-a-list',
      });
      expect(about.officialSiteUrl, '10');
      expect(about.updateEnabled, isTrue);
      expect(about.referenceProjects.length, 1);
      expect(about.referenceProjects.single.name, 'p');
      expect(about.acknowledgements, isEmpty);
    });

    test('版本/排行榜/反馈/封禁/负载模型解析容错', () {
      final version = LatestVersion.fromJson(const {
        'id': '9',
        'app_name': null,
        'version': 1.2,
        'file_size': '1024',
        'status': null,
      });
      expect(version.id, 9);
      expect(version.appName, '');
      expect(version.version, '1.2');
      expect(version.fileSize, 1024);

      final entry = LeaderboardEntry.fromJson(const {
        'rank': '2',
        'username': 3,
        'duration': 12.9,
        'is_me': 1,
      });
      expect(entry.rank, 2);
      expect(entry.username, '3');
      expect(entry.duration, 12);
      expect(entry.isMe, isFalse);

      final board = LeaderboardData.fromJson(const {
        'leaderboard': [
          {'rank': 1, 'username': 'u'},
          'skip',
        ],
        'me': 'not-a-map',
        'total_users': '5',
      });
      expect(board.leaderboard.length, 1);
      expect(board.leaderboard.single.rank, 1);
      expect(board.me, isNull);
      expect(board.totalUsers, 5);
      expect(board.period, 'total');

      final feedback = FeedbackItem.fromJson(const {
        'id': '3',
        'title': 't',
        'images': ['a', 1, null],
        'resolveImages': 'not-list',
        'hasErrorLogs': 1,
        'hasAllLogs': true,
      });
      expect(feedback.id, 3);
      expect(feedback.title, 't');
      expect(feedback.images, ['a']);
      expect(feedback.resolveImages, isEmpty);
      expect(feedback.hasErrorLogs, isFalse);
      expect(feedback.hasAllLogs, isTrue);

      final notif = FeedbackNotification.fromJson(const {
        'id': 4,
        'resolve_images': ['x', 2],
      });
      expect(notif.id, 4);
      expect(notif.resolveImages, ['x']);

      final nick = NicknameChangeNotice.fromJson(const {
        'id': 5,
        'old_nickname': 'old',
        'new_nickname': null,
      });
      expect(nick.id, 5);
      expect(nick.oldNickname, 'old');
      expect(nick.newNickname, '');

      final ban = BanStatus.fromJson(const {'banned': 'true', 'type': null});
      expect(ban.banned, isFalse);
      expect(ban.type, 'account');

      final load = ServerLoadStatus.fromJson(const {
        'rateLimited': true,
        'activeSyncCount': '8',
        'busy': 0,
        'suggestedDelaySeconds': '30',
        'bandwidthUsagePercent': 1.9,
      });
      expect(load.rateLimited, isTrue);
      expect(load.activeSyncCount, 8);
      expect(load.busy, isFalse);
      expect(load.suggestedDelaySeconds, 30);
      expect(load.bandwidthUsagePercent, 1);
    });
  });
}
