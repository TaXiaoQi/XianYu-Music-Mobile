import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_scoped_query.dart';
import 'package:xianyu_music_mobile/src/home/daily_recommend_plan.dart';
import 'package:xianyu_music_mobile/src/home/guess_like_rules.dart'
    show bindRecommendRulesBridge;

void main() {
  group('日推非 MF 平台轮转任务规划', () {
    test('最多 11 个任务且每个关键词只绑定 1~2 个平台，平台无重复', () {
      final queries = [for (var i = 0; i < 14; i++) '歌手$i'];
      final platforms = ['kw', 'kg', 'wy', 'qq', 'mg', 'tx'];
      final plans = planDailyPlatformTasks(
        queries: queries,
        platforms: platforms,
        maxTasks: 11,
        platformsPerTask: 2,
      );
      expect(plans.length, 11);
      for (final plan in plans) {
        expect(plan.platforms.length, inInclusiveRange(1, 2));
        expect(plan.platforms.toSet().length, plan.platforms.length);
      }
    });

    test('跨任务覆盖全部主流平台且 (platform, query) 组合不重复', () {
      final platforms = ['kw', 'kg', 'wy', 'qq'];
      final plans = planDailyPlatformTasks(
        queries: const ['周杰伦', '林俊杰', '陈奕迅', '孙燕姿', '陶喆'],
        platforms: platforms,
      );
      final covered = <String>{};
      final pairKeys = <String>{};
      for (final plan in plans) {
        covered.addAll(plan.platforms);
        for (final p in plan.platforms) {
          expect(pairKeys.add('$p\u0000${plan.query}'), isTrue);
        }
      }
      expect(covered, containsAll(platforms));
    });

    test('输入重复关键词/平台去重，单平台输入安全且每任务最多一个平台', () {
      final plans = planDailyPlatformTasks(
        queries: const [' a ', 'a', 'b', 'b', 'c'],
        platforms: const ['wy', 'wy'],
        maxTasks: 11,
      );
      expect(plans.map((p) => p.query), ['a', 'b', 'c']);
      for (final plan in plans) {
        expect(plan.platforms, ['wy']);
      }
    });

    test('空平台/空关键词/maxTasks<=0 边界不抛异常', () {
      expect(
        planDailyPlatformTasks(
          queries: const ['a'],
          platforms: const [],
        ).length,
        1,
      );
      expect(
        planDailyPlatformTasks(queries: const [], platforms: const ['kw']),
        isEmpty,
      );
      expect(
        planDailyPlatformTasks(
          queries: const ['a'],
          platforms: const ['kw'],
          maxTasks: 0,
        ),
        isEmpty,
      );
    });
  });

  group('软截止预算与 worker 池', () {
    test('deadline 到点边界判断精确', () {
      final start = DateTime(2026, 12, 27, 12, 0, 0);
      final deadline = dailyBudgetDeadline(dailySearchSoftBudget, start);
      expect(dailySearchSoftBudget, const Duration(seconds: 8));
      expect(
        dailyBudgetExpired(deadline, start.add(const Duration(seconds: 7))),
        isFalse,
      );
      expect(dailyBudgetExpired(deadline, deadline), isTrue);
      expect(
        dailyBudgetExpired(
          deadline,
          deadline.add(const Duration(milliseconds: 1)),
        ),
        isTrue,
      );
    });

    test('软截止到期返回已完成部分结果、不抛异常，晚到任务不改写快照', () async {
      final sw = Stopwatch()..start();
      final result = await runDailySoftBudgetPool<String>(
        taskCount: 12,
        concurrency: 4,
        budget: const Duration(milliseconds: 60),
        runTask: (index) async {
          if (index < 2) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return 'fast-$index';
          }
          if (index == 2) {
            throw StateError('模拟单源失败');
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
          return 'late-$index';
        },
      );
      expect(sw.elapsedMilliseconds, lessThan(250));
      expect(result, containsAll(<String>['fast-0', 'fast-1']));
      expect(result.any((e) => e.startsWith('late-')), isFalse);
      final snapshot = List<String>.of(result);
      await Future<void>.delayed(const Duration(milliseconds: 420));
      expect(result, snapshot);
    });

    test('全部任务在预算内完成时正常返回全部结果', () async {
      final result = await runDailySoftBudgetPool<int>(
        taskCount: 5,
        concurrency: 3,
        budget: const Duration(seconds: 1),
        runTask: (index) async => index * 2,
      );
      expect(result, [0, 2, 4, 6, 8]);
    });
  });

  group('日推候选收集预算常量', () {
    test('搜索软预算 8s、单源 5s、MF 6s、并发 8、收集硬兜底 10s、网盘约 3s', () {
      expect(dailySearchSoftBudget, const Duration(seconds: 8));
      expect(dailySingleSourceSearchTimeout, const Duration(seconds: 5));
      expect(dailyMfSearchTimeout, const Duration(seconds: 6));
      expect(dailySearchConcurrency, 8);
      expect(dailyCollectionHardBudget, const Duration(seconds: 10));
      expect(
        dailyCloudTotalBudget.inMilliseconds,
        inInclusiveRange(2500, 3500),
      );
      expect(
        dailyCloudKeywordBudget.inMilliseconds,
        inInclusiveRange(2500, 3500),
      );
    });
  });

  group('网盘遍历 shouldStop / totalBudget / maxResults 判据', () {
    final now = DateTime(2026, 12, 27, 12);
    test('默认无预算/无回调不停止', () {
      expect(cloudQueryShouldStop(now: now), isFalse);
    });
    test('maxResults 达到即停止，未达到不停止', () {
      expect(
        cloudQueryShouldStop(now: now, resultCount: 19, maxResults: 20),
        isFalse,
      );
      expect(
        cloudQueryShouldStop(now: now, resultCount: 20, maxResults: 20),
        isTrue,
      );
    });
    test('deadline 到期与 shouldStop=true 独立生效', () {
      expect(
        cloudQueryShouldStop(
          now: now,
          deadline: now.subtract(const Duration(milliseconds: 1)),
        ),
        isTrue,
      );
      expect(cloudQueryShouldStop(now: now, shouldStop: () => true), isTrue);
      expect(cloudQueryShouldStop(now: now, shouldStop: () => false), isFalse);
    });
  });
  group('日推候选发行时间桥接适配', () {
    test('透传 Map JSON 给 Core 规则桥并过滤空/非 Map 来源', () {
      final seen = <String>[];
      bindRecommendRulesBridge(
        extractReleaseTs: (String rawJson) {
          seen.add(rawJson);
          return rawJson == '{"publishTime":1765000000000}' ? 1765000000 : 0;
        },
      );
      expect(
        extractReleaseTimestampSeconds([
          null,
          'bad',
          {'publishTime': 1765000000000},
        ]),
        1765000000,
      );
      expect(seen, ['{"publishTime":1765000000000}']);
    });
  });
}
