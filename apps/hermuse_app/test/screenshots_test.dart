import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_client/hermes_client.dart';
import 'package:hermes_client/testing.dart';
import 'package:hermuse_app/computer/browser_parts.dart' show FrameImage;
import 'package:hermuse_app/panel/identity.dart' show MemoryEditor;
import 'package:hermuse_app/panel/profile_panel.dart' show ProfilePanel;
import 'package:hermuse_app/shell/app.dart';
import 'package:hermuse_app/shell/agent_avatar.dart' show AgentPortrait;
import 'package:hermuse_app/shell/agents.dart';
import 'package:hermuse_app/shell/brand.dart';
import 'package:hermuse_app/sidebar/side_chats.dart';
import 'package:hermuse_app/thread/thread_view.dart';
import 'package:hermuse_chat/hermuse_chat.dart';
import 'package:hermuse_data/hermuse_data.dart';
import 'package:hermuse_data/native.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:yellow_stick_ui/yellow_stick_ui.dart';
import 'package:yellow_stick_ui_core/yellow_stick_ui_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket/testing.dart';
import 'package:web_socket/web_socket.dart';

/// Screenshot + interaction evidence for the Flutter surface.
///
/// Screenshots render the real app with the real Inter fonts; interaction
/// tests drive the app through [ChatController] and the actual widgets.
/// The app is pumped with provider overrides: an in-memory database, a
/// memory secret store, and a scripted [FakeHermesTransport] whose
/// `session.resume` transcript resembles the old demo conversation.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  final packageRoot = _packageRoot();
  await _loadInter(packageRoot);
  await _loadEmojiFallback();

  _runScreenshotTest(
    testerName: 'wide',
    size: const Size(1938, 1062),
    fileName: 'wide-1938x1062.png',
  );
  _runScreenshotTest(
    testerName: 'wide-1440',
    size: const Size(1440, 900),
    fileName: 'wide-1440x900.png',
  );
  _runScreenshotTest(
    testerName: 'medium-1023',
    size: const Size(1023, 900),
    fileName: 'medium-1023x900.png',
  );
  _runScreenshotTest(
    testerName: 'tablet-768',
    size: const Size(768, 900),
    fileName: 'tablet-768x900.png',
  );
  _runScreenshotTest(
    testerName: 'compact',
    size: const Size(390, 844),
    fileName: 'compact-390x844.png',
  );
  _runScreenshotTest(
    testerName: 'compact-500',
    size: const Size(500, 900),
    fileName: 'compact-500x900.png',
  );

  group('agents', () {
    for (final size in [const Size(1440, 900), const Size(390, 844)]) {
      testWidgets('should create a real agent on one server at $size', (
        tester,
      ) async {
        final harness = await _Harness.open();
        addTearDown(harness.dispose);
        final profiles = _ProfilesFixture(harness.fake);
        await _pumpApp(tester, size, harness);
        expect(harness.calls('profiles.create'), isEmpty);
        await tester.tap(find.byType(AgentSwitcher));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create agent…'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(YsDialog),
            matching: find.byType(YsInputBox),
          ),
          'Research partner',
        );
        await tester.enterText(
          find.descendant(
            of: find.byType(YsDialog),
            matching: find.byType(YsTextArea),
          ),
          'Research carefully. Cite original sources.',
        );
        await tester.tap(find.text('Save agent'));
        await tester.pumpAndSettle();
        expect(harness.calls('profiles.create'), hasLength(1));
        final created = harness.calls('profiles.create').single;
        expect(created['soul'], 'Research carefully. Cite original sources.');
        expect(created['mirror_credentials'], isTrue);
        expect(created['share_auth'], isTrue);
        expect(profiles.prompts['default'], 'Original independent SOUL');
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HermuseApp)),
        );
        expect(
          container.read(activeThreadProvider).value?.profile,
          created['name'],
        );
        tester.view.physicalSize = size.width > 600
            ? const Size(390, 844)
            : const Size(1440, 900);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(AgentSwitcher));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hermuse').last);
        await tester.pumpAndSettle();
        expect(container.read(activeThreadProvider).value?.profile, 'default');
        await tester.tap(find.byType(AgentSwitcher));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Research partner').last);
        await tester.pumpAndSettle();
        expect(
          container.read(activeThreadProvider).value?.profile,
          created['name'],
        );
        expect(
          profiles.prompts[created['name']],
          'Research carefully. Cite original sources.',
        );
      });
    }

    testWidgets(
      'should open the avatar editor without overwriting the stored prompt',
      (tester) async {
        final harness = await _Harness.open();
        addTearDown(harness.dispose);
        final profiles = _ProfilesFixture(harness.fake);
        await _pumpApp(tester, const Size(1440, 900), harness);
        await tester.tap(_icon(YsIcon.pencil));
        await tester.pumpAndSettle();
        final prompt = find.descendant(
          of: find.byType(YsDialog),
          matching: find.byType(YsTextArea),
        );
        expect(
          tester.widget<YsTextArea>(prompt).controller.text,
          'Original independent SOUL',
        );
        expect(harness.calls('profiles.configure'), isEmpty);
        await tester.enterText(prompt, 'Only the original agent changes.');
        await tester.tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is YsPressable && widget.semanticLabel == 'Aya avatar',
          ),
        );
        await tester.tap(find.text('Save agent'));
        await tester.pumpAndSettle();
        expect(profiles.prompts['default'], 'Only the original agent changes.');
        expect(harness.calls('profiles.configure').single['name'], 'default');
      },
    );

    testWidgets('should keep a partially created agent as the retry target', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final profiles = _ProfilesFixture(harness.fake)..failNextConfigure = true;
      await _pumpApp(tester, const Size(1440, 900), harness);
      await tester.tap(find.byType(AgentSwitcher));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create agent…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save agent'));
      await tester.pumpAndSettle();
      expect(harness.calls('profiles.create'), hasLength(1));
      await tester.tap(find.text('Save agent'));
      await tester.pumpAndSettle();
      expect(harness.calls('profiles.create'), hasLength(1));
      expect(profiles.prompts, hasLength(2));
      expect(find.byType(YsDialog), findsNothing);
    });

    testWidgets(
      'should honor reduced motion and animate only the original profile',
      (tester) async {
        late BuildContext context;
        const chat = ChatState(
          agentName: 'Hermuse',
          threads: [],
          activeThreadId: '',
        );
        Future<void> mount(bool reduced) => tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Builder(
              builder: (value) {
                context = value;
                return const SizedBox();
              },
            ),
          ),
        );
        await mount(false);
        expect(
          (agentImage(
            context,
            profile: 'default',
            chat: chat,
          ) as AssetImage).assetName,
          'assets/images/agents/hermuse/connecting.webp',
        );
        expect(
          (agentImage(
            context,
            profile: 'another',
            chat: chat,
          ) as AssetImage).assetName,
          'assets/images/agents/hermuse.webp',
        );
        const aya = AgentProfile(
          profile: 'aya',
          displayName: 'Aya',
          avatarId: 'aya',
        );
        expect(
          (agentImage(
            context,
            profile: 'aya',
            agent: aya,
            chat: chat,
          ) as AssetImage).assetName,
          'assets/images/agents/aya.webp',
        );
        await mount(true);
        expect(
          (agentImage(
            context,
            profile: 'default',
            chat: chat,
          ) as AssetImage).assetName,
          'assets/images/agents/hermuse.webp',
        );
      },
    );
  });
  group('interactions', () {
    testWidgets('Enter in composer sends and clears the field', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('hello from the test'), findsNothing);

      await tester.enterText(find.byType(EditableText).first, '');
      await tester.pump();
      await tester.enterText(
        find.byType(EditableText).first,
        'hello from the test',
      );
      await tester.pump();
      // Real-world path: physical Enter key (no shift) submits.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      // In the thread (the panel's Now row repeats the request).
      expect(
        find.descendant(
          of: find.byType(ThreadView),
          matching: find.text('hello from the test'),
        ),
        findsOneWidget,
      );
      final field = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(field.controller.text, isEmpty);
      expect(
        harness.fake.calls.where((c) => c.method == 'prompt.submit'),
        isNotEmpty,
      );
    });

    testWidgets('stop button appears while busy and calls session.interrupt', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.bySemanticsLabel('Stop'), findsNothing);

      await tester.enterText(find.byType(EditableText).first, 'book it');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(find.bySemanticsLabel('Stop'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Stop'));
      await tester.pumpAndSettle();
      expect(
        harness.fake.calls
            .where((c) => c.method == 'session.interrupt')
            .single
            .params['session_id'],
        'live-1',
      );
    });

    testWidgets('approval card answer sends the JSON-RPC reply', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);

      harness.fake.emitRequest('srq-9', 'approval', {
        'session_id': 'live-1',
        'request_id': 'r1',
        'command': 'rm -rf dist',
        'allow_permanent': false,
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('rm -rf dist'), findsOneWidget);

      await tester.tap(find.text('Allow once'));
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      expect(harness.fake.replies['srq-9']?['result'], {'choice': 'once'});
    });

    testWidgets('add-instance flow shows the 401 login error', (tester) async {
      final db = openMemoryDatabase();
      addTearDown(db.close);
      final httpClient = MockClient((request) async {
        if (request.url.path == '/api/status') {
          return http.Response(
            '{"version":"0.21.5","auth_required":true,'
            '"auth_providers":["basic"],"auth_flows":["cookie"]}',
            200,
          );
        }
        return http.Response('{"detail":"bad credentials"}', 401);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hermuseDatabaseProvider.overrideWithValue(db),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            httpClientProvider.overrideWithValue(httpClient),
            transportFactoryProvider.overrideWith(
              (ref) =>
                  (instance) => DashboardTransport.connect(
                    instance: instance,
                    secrets: ref.read(secretStoreProvider),
                    httpClient: ref.read(httpClientProvider),
                  ),
            ),
          ],
          child: const HermuseApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connect to a machine'), findsWidgets);
      await tester.tap(
        find.widgetWithText(YsChoiceCard, 'Connect to a machine'),
      );
      await tester.pumpAndSettle();

      // One field now (URL); Name/Username/Password join after the probe.
      final fields = find.byType(EditableText);
      await tester.enterText(fields.first, 'https://hermes.example.com');
      await tester.pump();
      await tester.tap(find.widgetWithText(YsButton, 'Check'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hermes 0.21.5'), findsOneWidget);

      await tester.enterText(fields.at(2), 'admin');
      await tester.enterText(fields.at(3), 'wrong');
      await tester.tap(find.widgetWithText(YsButton, 'Save and connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('401'), findsOneWidget);
      expect(await db.loadInstances(), isEmpty);
    });
    testWidgets('auth failure shows sign-in form, sign-in retries the chat', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('Sign in again'), findsNothing);

      // The stored password stops working mid-session (rotated server-side).
      harness.fake.setState(
        ConnectionState.error,
        const HermesAuthFailed('401 Unauthorized', statusCode: 401),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Sign in again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      // Empty submit validates locally without touching the store.
      await tester.tap(find.widgetWithText(YsButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your username and password.'), findsOneWidget);

      // Rejected credentials surface the server sentence, store nothing.
      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'admin');
      await tester.enterText(fields.at(1), 'wrong');
      await tester.pump();
      await tester.tap(find.widgetWithText(YsButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid credentials'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HermuseApp)),
      );
      final secrets = container.read(secretStoreProvider);
      expect(
        await secrets.read(_Harness.instanceId, SecretKeys.password),
        isNull,
      );

      // Accepted credentials are stored, the connection reopens and the chat
      // leaves the error state.
      await tester.enterText(fields.at(1), _Harness.goodPassword);
      await tester.pump();
      await tester.tap(find.widgetWithText(YsButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(
        await secrets.read(_Harness.instanceId, SecretKeys.password),
        _Harness.goodPassword,
      );
      expect(find.textContaining('Sign in again'), findsNothing);
    });

    testWidgets('reply preview appears and cancels', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.bySemanticsLabel('Cancel reply'), findsNothing);

      final controller = await harness.controller(tester);
      controller.startReply('row-1');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Cancel reply'), findsOneWidget);
      expect(find.textContaining('find me flights from Lisbon'), findsWidgets);

      await tester.tap(find.bySemanticsLabel('Cancel reply'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Cancel reply'), findsNothing);
      expect(controller.state.replyToId, isNull);
    });

    testWidgets('empty chats panel starts a side chat with its own header', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('Start a side chat'), findsNothing);

      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      // No side chat yet: the empty state only, no Main chat row.
      expect(find.text('Start a side chat'), findsOneWidget);
      expect(find.text('Main chat'), findsNothing);
      await _capture(tester, 'side-chats-empty.png');

      final controller = await harness.controller(tester);
      await tester.tap(find.widgetWithText(YsButton, 'New side chat'));
      await tester.pumpAndSettle();
      expect(controller.state.threads.length, 2);
      expect(controller.state.activeThreadId, startsWith('draft-'));
      // The panel closed on the new chat: Back + untitled title pill.
      expect(find.text('Start a side chat'), findsNothing);
      expect(find.bySemanticsLabel('Back to main chat'), findsOneWidget);
      expect(find.text('New side chat'), findsOneWidget);

      await _capture(tester, 'proof-side-chat.png');

      await tester.tap(find.bySemanticsLabel('Back to main chat'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'stored-1');
      expect(find.text('Chats'), findsOneWidget);
    });

    testWidgets('panel tab switch shows Approvals empty text', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('Nothing yet'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Approvals'));
      await tester.pumpAndSettle();
      expect(find.text('No approvals yet'), findsOneWidget);
      expect(find.text('Nothing yet'), findsNothing);

      // Identity: the name with Edit, then the SOUL and MEMORY cards.
      await tester.tap(find.bySemanticsLabel('Identity'));
      await tester.pumpAndSettle();
      expect(find.text('SOUL'), findsOneWidget);
      expect(find.text('MEMORY'), findsOneWidget);
      expect(find.text('ACCESS WITH CARE'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Connectors'), findsNothing);
    });

    testWidgets('Activity groups by day and opens rows of this chat', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      Map<String, Object?> task(
        String id,
        String sessionId,
        String title,
        String summary,
        String tool,
        DateTime at,
      ) => {
        'id': id,
        'session_id': sessionId,
        'turn_id': 't-$id',
        'title': title,
        'summary': summary,
        'status': 'completed',
        'source': 'chat',
        'started_at': at.subtract(const Duration(minutes: 1)).toIso8601String(),
        'finished_at': at.toIso8601String(),
        'tools': [tool],
      };
      // Newest first, as the plugin serves them.
      final tasks = [
        task(
          't4',
          'side-fjord',
          'Find direct flights to Oslo',
          'Direct flights Lisbon → Oslo: 2 daily, from €89',
          'web_search',
          now,
        ),
        task(
          't3',
          'other-surface',
          'Check Lisbon to Oslo fares',
          'Opened norwegian.com — fares from €89',
          'browser_navigate',
          now.subtract(const Duration(minutes: 2)),
        ),
        task(
          't2',
          'side-fjord',
          'Open the Flåm railway timetable',
          'Opened fjordtours.com — Flåm railway timetable',
          'browser_navigate',
          yesterday.add(const Duration(minutes: 4)),
        ),
        task(
          't1',
          'side-fjord',
          'Plan a fjord day trip',
          'Norway in a Nutshell: 3 day-trip options from Bergen',
          'web_search',
          yesterday,
        ),
      ];
      await _pumpApp(
        tester,
        const Size(1938, 1062),
        harness,
        plugin: {
          'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
          'GET /api/plugins/hermuse/tasks': (_) => {'tasks': tasks},
        },
      );
      final controller = await harness.controller(tester);

      Finder inPanel(String text) => find.descendant(
        of: find.byType(ProfilePanel),
        matching: find.text(text),
      );
      expect(inPanel('Today'), findsOneWidget);
      expect(inPanel('Yesterday'), findsOneWidget);
      expect(inPanel('Find direct flights to Oslo'), findsOneWidget);
      expect(
        inPanel('Direct flights Lisbon → Oslo: 2 daily, from €89'),
        findsOneWidget,
      );
      expect(inPanel('Plan a fjord day trip'), findsOneWidget);
      // Newest first.
      expect(
        _top(tester, 'Find direct flights to Oslo'),
        lessThan(_top(tester, 'Check Lisbon to Oslo fares')),
      );
      await _capture(tester, 'proof-panel-activity.png');

      // Ran elsewhere (CLI, Telegram, …): shown, nothing to open.
      await tester.tap(inPanel('Check Lisbon to Oslo fares'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'stored-1');

      await tester.tap(inPanel('Find direct flights to Oslo'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'side-fjord');
    });

    testWidgets('Activity shows the running turn under Now; Stop interrupts', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(
        tester,
        const Size(1938, 1062),
        harness,
        plugin: {
          'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
          'GET /api/plugins/hermuse/tasks': (_) => {'tasks': <Object?>[]},
        },
      );
      final controller = await harness.controller(tester);
      Finder inPanel(String text) => find.descendant(
        of: find.byType(ProfilePanel),
        matching: find.text(text),
      );
      expect(inPanel('Now'), findsNothing);
      expect(inPanel('Connected'), findsOneWidget);

      await tester.enterText(
        find.byType(EditableText).first,
        'Book the night train to Bergen',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final step = controller.state.agentStep;
      expect(step, isNotNull);
      expect(inPanel('Now'), findsOneWidget);
      expect(inPanel('Book the night train to Bergen'), findsOneWidget);
      // The live step shows under the name and on the row.
      expect(inPanel(step!), findsNWidgets(2));
      expect(inPanel('Connected'), findsNothing);
      await _capture(tester, 'proof-panel-activity-now.png');

      await tester.tap(
        find.bySemanticsLabel('Stop Book the night train to Bergen'),
      );
      await tester.pump();
      expect(
        harness.fake.calls
            .where((c) => c.method == 'session.interrupt')
            .single
            .params['session_id'],
        'live-1',
      );
    });

    testWidgets('pending approval lists in Approvals until answered', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);

      harness.fake.emitRequest('srq-9', 'approval', {
        'session_id': 'live-1',
        'request_id': 'r1',
        'command': 'mkdir -p /tmp/test && rm -rf /tmp/test',
        'allow_permanent': false,
      });
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Approvals'));
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      // The row names the command, not the question.
      final command = find.text('mkdir -p /tmp/test && rm -rf /tmp/test');
      expect(command, findsOneWidget);
      await _capture(tester, 'proof-panel-approvals.png');

      await tester.tap(find.text('Allow once'));
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(command, findsNothing);
      expect(find.text('No approvals yet'), findsOneWidget);
    });

    testWidgets('Upcoming groups jobs; the sheet shows run history and acts', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final now = DateTime.now();
      final deleted = <String>[];
      // Next run of a job at [hour] (local), on [days] (Dart weekdays).
      DateTime nextAt(int hour, [Set<int>? days]) {
        var t = DateTime(now.year, now.month, now.day, hour);
        while (!t.isAfter(now) || (days != null && !days.contains(t.weekday))) {
          t = DateTime(t.year, t.month, t.day + 1, hour);
        }
        return t;
      }

      DateTime daysBefore(DateTime t, int days) =>
          DateTime(t.year, t.month, t.day - days, t.hour);
      final reminderAt = DateTime(now.year, now.month, now.day + 2, 9, 15);
      // Hermes 0.21.5 rows; no scheduler heartbeat: the gateway is not up.
      Map<String, Object?> job(
        String id,
        String name,
        String expr, {
        Map<String, Object?>? schedule,
        DateTime? next,
        DateTime? last,
        String? lastStatus,
        String? origin,
        bool paused = false,
      }) => {
        'id': id,
        'name': name,
        'schedule': schedule ?? {'kind': 'cron', 'expr': expr, 'display': expr},
        'enabled': !paused,
        'state': paused ? 'paused' : 'scheduled',
        'next_run_at': paused ? null : next?.toIso8601String(),
        'last_run_at': last?.toIso8601String(),
        'last_status': lastStatus,
        'last_error': lastStatus == 'error'
            ? 'Provider returned 429: rate limit reached'
            : null,
        'origin': origin == null ? null : {'source': origin, 'key': id},
        'scheduler_heartbeat_age_s': null,
      };
      final lastDigest = daysBefore(nextAt(7, {1, 2, 3, 4, 5}), 1);
      int epoch(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
      await _pumpApp(
        tester,
        const Size(1938, 1062),
        harness,
        plugin: {
          'GET /api/cron/jobs': (_) => {
            'data': [
              // Hermuse maintenance: hidden.
              job(
                'feed',
                'Hermuse feed (daily)',
                '0 8 * * *',
                next: nextAt(8),
                origin: 'hermuse',
              ),
              job(
                'heartbeat',
                'Hermuse heartbeat',
                '',
                schedule: {
                  'kind': 'interval',
                  'minutes': 30,
                  'display': 'every 30m',
                },
                next: now.add(const Duration(minutes: 12)),
                origin: 'hermuse',
              ),
              job(
                'passport',
                'Renew the passport',
                '',
                schedule: {
                  'kind': 'once',
                  'run_at': reminderAt.toIso8601String(),
                  'display': 'once',
                },
                next: reminderAt,
              ),
              job('plants', 'Water the plants', '0 18 * * *', paused: true),
              job(
                'digest',
                'News digest',
                '0 7 * * 1-5',
                next: nextAt(7, {1, 2, 3, 4, 5}),
                last: lastDigest,
                lastStatus: 'ok',
              ),
            ],
          },
          'GET /api/cron/jobs/digest/runs': (_) => {
            'runs': [
              {
                'id': 'cron_digest_2',
                'started_at': epoch(lastDigest),
                'ended_at': epoch(lastDigest) + 40,
                'end_reason': 'cron_complete',
                'is_active': false,
              },
              {
                'id': 'cron_digest_1',
                'started_at': epoch(daysBefore(lastDigest, 1)),
                'ended_at': epoch(daysBefore(lastDigest, 1)) + 5,
                'end_reason': 'error',
                'is_active': false,
              },
            ],
          },
          'GET /api/sessions/cron_digest_2/messages': (_) => {
            'messages': [
              {
                'role': 'assistant',
                'content': 'Top stories: the Bergen line reopens next week.',
              },
            ],
          },
          'GET /api/cron/jobs/heartbeat/runs': (_) => {'runs': <Object?>[]},
          'DELETE /api/cron/jobs/digest': (_) {
            deleted.add('digest');
            return {'ok': true};
          },
        },
      );

      await tester.tap(find.bySemanticsLabel('Upcoming'));
      await tester.pumpAndSettle();
      Finder inPanel(String text) => find.descendant(
        of: find.byType(ProfilePanel),
        matching: find.text(text),
      );
      for (final heading in ['Reminders', 'Daily', 'Weekly', 'Heartbeat']) {
        expect(inPanel(heading), findsOneWidget, reason: heading);
      }
      expect(inPanel('Other recurring'), findsNothing);
      expect(find.text('Hermuse feed (daily)'), findsNothing);
      expect(
        _top(tester, 'Renew the passport'),
        lessThan(_top(tester, 'Water the plants')),
      );
      expect(
        inPanel(
          '${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][reminderAt.month - 1]} '
          '${reminderAt.day}, 9:15 AM',
        ),
        findsOneWidget,
      );
      expect(inPanel('Every day at 6:00 PM · Paused'), findsOneWidget);
      expect(find.textContaining("scheduler isn't running"), findsOneWidget);
      await _capture(tester, 'proof-panel-upcoming.png');

      // The sheet: schedule, next run, history; the heartbeat has no Delete.
      await tester.tap(find.text('News digest'));
      await tester.pumpAndSettle();
      expect(find.text('Run history'), findsOneWidget);
      expect(
        find.text('Top stories: the Bergen line reopens next week.'),
        findsOneWidget,
      );
      expect(find.textContaining('Done'), findsOneWidget);
      expect(find.textContaining('Failed'), findsOneWidget);
      expect(find.widgetWithText(YsButton, 'Run now'), findsOneWidget);
      await _capture(tester, 'proof-upcoming-sheet.png');

      // Delete asks first; Cancel keeps the job.
      await tester.tap(find.widgetWithText(YsButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this item?'), findsOneWidget);
      await tester.tap(find.widgetWithText(YsButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(deleted, isEmpty);
      expect(find.text('Run history'), findsOneWidget);

      await tester.tap(find.widgetWithText(YsButton, 'Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(YsButton, 'Delete'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(deleted, ['digest']);
      expect(find.text('Run history'), findsNothing);
      expect(find.text('News digest'), findsNothing);

      // A heartbeat sheet: pause and run now only.
      await tester.tap(find.text('Hermuse heartbeat'));
      await tester.pumpAndSettle();
      expect(find.text('Has not run yet'), findsOneWidget);
      expect(find.widgetWithText(YsButton, 'Pause'), findsOneWidget);
      expect(find.widgetWithText(YsButton, 'Delete'), findsNothing);
    });

    testWidgets('Identity memory editor saves edited entries', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final puts = <String, Object?>{};
      await _pumpApp(
        tester,
        const Size(1938, 1062),
        harness,
        plugin: {
          'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
          'GET /api/plugins/hermuse/tasks': (_) => {'tasks': <Object?>[]},
          'GET /api/plugins/hermuse/memory/memory': (_) => {
            'target': 'memory',
            'entries': ['Trip to Oslo in May', 'Prefers trains over flights'],
            'updated_at': '2026-10-01T09:00:00Z',
          },
          'GET /api/plugins/hermuse/memory/user': (_) => {
            'target': 'user',
            'entries': ['Name: Sam, lives in Nantes'],
            'updated_at': '2026-09-28T09:00:00Z',
          },
          'PUT /api/plugins/hermuse/memory/memory': (request) {
            puts['memory'] = jsonDecode(request.body);
            return {'ok': true};
          },
          'PUT /api/plugins/hermuse/memory/user': (request) {
            puts['user'] = jsonDecode(request.body);
            return {'ok': true};
          },
        },
      );
      await tester.tap(find.bySemanticsLabel('Identity'));
      await tester.pumpAndSettle();
      expect(find.text('10.01.26'), findsOneWidget);
      await _capture(tester, 'proof-panel-identity.png');

      await tester.tap(find.bySemanticsLabel(RegExp('^Open memory')));
      await tester.pumpAndSettle();
      expect(find.text('MEMORY.md'), findsOneWidget);
      expect(find.text('USER.md'), findsOneWidget);
      expect(find.textContaining('long-term memory'), findsOneWidget);
      await _capture(tester, 'proof-identity-memory.png');

      Finder field(String text) => find.descendant(
        of: find.byType(MemoryEditor),
        matching: find.byWidgetPredicate(
          (w) => w is EditableText && w.controller.text == text,
        ),
      );
      await tester.enterText(
        field('Prefers trains over flights'),
        'Prefers night trains',
      );
      await tester.tap(find.bySemanticsLabel('Delete MEMORY.md entry 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Add MEMORY.md entry'));
      await tester.pumpAndSettle();
      // The new entry's box has the caret, ready to type.
      expect(tester.widget<EditableText>(field('')).focusNode.hasFocus, isTrue);
      await _capture(tester, 'proof-identity-memory-added.png');
      await tester.enterText(field(''), 'Allergic to peanuts');
      await tester.tap(find.widgetWithText(YsButton, 'Save'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(puts, {
        'memory': {
          'entries': ['Prefers night trains', 'Allergic to peanuts'],
        },
      });
      // Saved: the editor closes back to the Identity tab.
      expect(find.text('MEMORY.md'), findsNothing);
      expect(find.text('SOUL'), findsOneWidget);
    });

    testWidgets('Settings → Permissions sets the approvals mode', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final sets = <Map<String, Object?>>[];
      var mode = 'smart';
      harness.fake
        ..on('config.get', (_) => {'value': mode})
        ..on('config.set', (params) {
          sets.add(params);
          mode = '${params['value']}';
          return {'key': params['key'], 'value': mode};
        });
      await _pumpApp(tester, const Size(1938, 1062), harness);
      await tester.tap(find.bySemanticsLabel('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      expect(find.text('Permissions'), findsOneWidget);
      expect(find.text('No connectors yet'), findsOneWidget);
      for (final mode in ApprovalsMode.values) {
        expect(find.text(mode.label), findsOneWidget);
      }
      final manual = find.text(ApprovalsMode.manual.label);
      await tester.ensureVisible(manual);
      await tester.pumpAndSettle();
      await _capture(tester, 'proof-settings-permissions.png');

      await tester.tap(manual);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(sets, hasLength(1));
      expect(sets.single, containsPair('key', approvalsModeKey));
      expect(sets.single, containsPair('value', 'manual'));
      expect(tester.getSemantics(manual), isSemantics(isChecked: true));
      expect(find.textContaining('Not saved'), findsNothing);
    });

    testWidgets('Identity SOUL editor saves SOUL.md', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final profiles = _ProfilesFixture(harness.fake);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      await tester.tap(find.bySemanticsLabel('Identity'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(RegExp('^Open SOUL.md')));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text('SOUL.md'), findsOneWidget);
      expect(find.text('About this file'), findsOneWidget);
      final soul = find.byWidgetPredicate(
        (w) =>
            w is EditableText &&
            w.controller.text == 'Original independent SOUL',
      );
      expect(soul, findsOneWidget);
      await _capture(tester, 'proof-identity-soul.png');

      await tester.enterText(soul, 'Warm, brief, plans trips by train.');
      await tester.tap(find.widgetWithText(YsButton, 'Save'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(profiles.prompts['default'], 'Warm, brief, plans trips by train.');
      expect(find.text('About this file'), findsNothing);
    });

    testWidgets('a scheduled brief shows as a status line, not a bubble', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      harness.fake.on(
        'session.resume',
        (_) => {
          'session_id': 'live-1',
          'message_count': 2,
          'info': {'title': 'Trip planning'},
          'messages': [
            {
              'role': 'user',
              'text':
                  '[Cronjob "Morning briefing" output — deliver this to '
                  'the user]\n\nOslo: 9°C, light rain.',
              'row_id': 1,
            },
            {
              'role': 'assistant',
              'text': 'Good morning! Oslo is 9°C with light rain today.',
              'row_id': 2,
            },
          ],
        },
      );
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('Scheduled: Morning briefing'), findsOneWidget);
      expect(find.textContaining('[Cronjob'), findsNothing);
      expect(
        find.text('Good morning! Oslo is 9°C with light rain today.'),
        findsOneWidget,
      );
      await _capture(tester, 'proof-chat-scheduled-notice.png');
    });

    testWidgets('Goals, Feed and Ideas show their sections and menus', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      Map<String, Object?> goal(
        String id,
        String title, {
        String source = 'user',
        String statusLine = '',
        String? parent,
        bool done = false,
      }) => {
        'id': id,
        'title': title,
        'category': 'travel',
        'why': '',
        'target_date': '',
        'status': done ? 'done' : 'tracking',
        'file': 'goals/$id.md',
        'created_at': '',
        'timeline': <Object?>[],
        'source': source,
        'status_line': statusLine,
        'done': done,
        'parent_id': parent,
      };
      Map<String, Object?> idea(
        String id,
        String title,
        String pitch,
        String group,
        String icon,
      ) => {
        'id': id,
        'title': title,
        'pitch': pitch,
        'group': group,
        'first_step': '',
        'file': '',
        'created_at': '',
        'feedback': <Object?>[],
        'icon': icon,
        'seeded': id.startsWith('seed-'),
      };
      await _pumpApp(
        tester,
        _desktop,
        harness,
        plugin: {
          ..._feedRoutes(),
          'GET /api/plugins/hermuse/feed': (_) => {
            'posts': [
              {
                'id': 'p1',
                'title': 'Oslo in May',
                'topic': 'travel',
                'body':
                    'Fjords are thawing and the **coastal ferries** are back '
                    'on their summer timetable.\n\n- Flåm railway: daily\n'
                    '- Hurtigruten: from May 2',
                'sources': ['https://www.visitnorway.com/'],
                'file': 'feed/p1.md',
                'created_at': '2026-09-27T08:05:00',
                'reactions': <String, String>{},
                'why': 'You are planning an Oslo trip for May.',
              },
            ],
          },
          'GET /api/plugins/hermuse/goals': (_) => {
            'goals': [
              goal(
                'g1',
                'Oslo trip in May',
                source: 'agent',
                statusLine: 'Flights booked; hotel still open',
              ),
              goal(
                'g2',
                'Book the Oslo hotel',
                source: 'agent',
                parent: 'g1',
                statusLine: 'Three options shortlisted',
              ),
              goal('g3', 'Run a 10k', statusLine: '6k last Sunday'),
            ],
          },
          'GET /api/plugins/hermuse/ideas': (_) => {
            'ideas': [
              idea(
                'i1',
                'Pack list for Oslo',
                'A list tuned to May weather in Norway.',
                'Travel',
                'travel',
              ),
              idea(
                'seed-returns',
                'Track my returns',
                'I follow refunds until the money is back.',
                'Errands',
                'returns',
              ),
              idea(
                'seed-workout',
                'Plan my workouts',
                'A weekly plan that fits your calendar.',
                'Health',
                'workout',
              ),
            ],
          },
        },
      );
      await tester.tap(find.bySemanticsLabel('Close panel'));
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('Goals'));
      await tester.pumpAndSettle();
      expect(find.text('Tracking'), findsOneWidget);
      expect(find.text('Flights booked; hotel still open'), findsOneWidget);
      expect(
        _top(tester, 'Oslo trip in May'),
        lessThan(_top(tester, 'Run a 10k')),
      );
      await _capture(tester, 'proof-goals.png');

      await tester.tap(find.bySemanticsLabel('Feed'));
      await tester.pumpAndSettle();
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);
      expect(find.widgetWithText(YsButton, 'Generate'), findsOneWidget);
      await _capture(tester, 'proof-feed.png');
      await tester.tap(find.bySemanticsLabel('More actions for Oslo in May'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Why I created this'));
      await tester.pumpAndSettle();
      expect(
        find.text('You are planning an Oslo trip for May.'),
        findsOneWidget,
      );
      await _capture(tester, 'proof-feed-why.png');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('Ideas'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "I'm always thinking about new ways to help. My favorites land "
          'here.',
        ),
        findsOneWidget,
      );
      for (final group in ['Travel', 'Errands', 'Health']) {
        expect(find.text(group), findsOneWidget, reason: group);
      }
      await _capture(tester, 'proof-ideas.png');
    });

    testWidgets(
      'Goals: completing folds a goal into Completed goals and back',
      (tester) async {
        final harness = await _Harness.open();
        addTearDown(harness.dispose);
        const titles = {'g1': 'Run a 10k', 'g2': 'Read 12 books'};
        final done = {'g1': false, 'g2': true};
        final patches = <Object?>[];
        Map<String, Object?> goal(String id) => {
          'id': id,
          'title': titles[id],
          'category': 'health',
          'why': 'Feel better',
          'target_date': '',
          'status': done[id]! ? 'done' : 'tracking',
          'file': 'goals/$id.md',
          'created_at': '',
          'timeline': <Object?>[],
          'source': 'user',
          'status_line': '',
          'done': done[id],
          'parent_id': null,
        };
        Map<String, Object?> patch(String id, http.Request request) {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          patches.add(body);
          done[id] = body['done'] == true;
          return goal(id);
        }

        await _pumpApp(
          tester,
          _desktop,
          harness,
          plugin: {
            'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
            'GET /api/plugins/hermuse/goals': (_) => {
              'goals': [goal('g1'), goal('g2')],
            },
            'PATCH /api/plugins/hermuse/goals/g1': (r) => patch('g1', r),
            'PATCH /api/plugins/hermuse/goals/g2': (r) => patch('g2', r),
          },
        );
        await tester.tap(find.bySemanticsLabel('Close panel'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Goals'));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(find.text('Run a 10k'), findsOneWidget);
        // Folded: the completed goal is out of the active list.
        expect(find.text('Read 12 books'), findsNothing);
        await tester.tap(find.text('Completed goals (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Read 12 books'), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('Mark Run a 10k complete'));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(patches.last, {'done': true});
        expect(find.text('Completed goals (2)'), findsOneWidget);
        expect(find.text('No goals yet'), findsOneWidget);
        expect(
          _top(tester, 'Completed goals (2)'),
          lessThan(_top(tester, 'Run a 10k')),
        );
        await _capture(tester, 'proof-goals-completed.png');

        await tester.tap(
          find.bySemanticsLabel('More actions for Read 12 books'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark not done'));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(patches.last, {'done': false});
        expect(find.text('Completed goals (1)'), findsOneWidget);
        expect(find.text('No goals yet'), findsNothing);
        expect(
          _top(tester, 'Read 12 books'),
          lessThan(_top(tester, 'Completed goals (1)')),
        );
      },
    );

    testWidgets('Create goal says what is missing until title and why', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(
        tester,
        _desktop,
        harness,
        plugin: {
          'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
          'GET /api/plugins/hermuse/goals': (_) => {'goals': <Object?>[]},
        },
      );
      await tester.tap(find.bySemanticsLabel('Close panel'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Goals'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final health = find.text('Health');
      await tester.ensureVisible(health);
      await tester.tap(health);
      await tester.pumpAndSettle();
      Finder input(int index) => find
          .descendant(
            of: find.byType(YsDialog),
            matching: find.byType(EditableText),
          )
          .at(index);
      bool createEnabled() =>
          tester
              .widget<YsButton>(find.widgetWithText(YsButton, 'Create goal'))
              .onPressed !=
          null;
      expect(
        find.text('Add a title and say why it matters to create the goal.'),
        findsOneWidget,
      );
      expect(createEnabled(), isFalse);

      await tester.enterText(input(0), 'Swim twice a week');
      await tester.pumpAndSettle();
      expect(
        find.text('Say why it matters to create the goal.'),
        findsOneWidget,
      );
      expect(createEnabled(), isFalse);
      await _capture(tester, 'proof-goals-create-hint.png');

      await tester.enterText(input(1), 'Back pain');
      await tester.pumpAndSettle();
      expect(find.textContaining('to create the goal'), findsNothing);
      expect(createEnabled(), isTrue);
    });

    testWidgets('close panel then avatar button reopens it', (tester) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      expect(find.text('Nothing yet'), findsOneWidget);
      expect(find.bySemanticsLabel('Open panel'), findsNothing);

      await tester.tap(find.bySemanticsLabel('Close panel'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing yet'), findsNothing);
      expect(find.bySemanticsLabel('Open panel'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Open panel'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing yet'), findsOneWidget);

      await _capture(tester, 'proof-panel-reopened.png');
    });

    testWidgets('hovering rail and message actions shows tooltips', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      await _pumpApp(tester, const Size(1938, 1062), harness);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);

      await mouse.moveTo(tester.getCenter(find.bySemanticsLabel('Feed')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Feed'), findsWidgets);

      // Hovering a message reveals its actions, whose buttons carry tooltips.
      await mouse.moveTo(
        tester.getCenter(find.textContaining('Here are direct flights').first),
      );
      await tester.pumpAndSettle();
      await mouse.moveTo(
        tester.getCenter(find.bySemanticsLabel('Reply').first),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Reply'), findsWidgets);
    });
  });

  group('side chats', () {
    testWidgets('panel: Main chat, pinned first; hover shows time and menu', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();

      // Main chat, then the pinned side chat, then by last activity; the
      // archived one is not listed. The floating Chats pill hides.
      expect(_top(tester, 'Main chat'), lessThan(_top(tester, 'Oslo hotels')));
      expect(
        _top(tester, 'Oslo hotels'),
        lessThan(_top(tester, 'Fjord day trips')),
      );
      expect(
        _top(tester, 'Fjord day trips'),
        lessThan(_top(tester, 'Night train to Bergen')),
      );
      expect(find.text('Visa questions'), findsNothing);
      expect(_icon(YsIcon.pin), findsOneWidget);
      expect(find.text('Chats'), findsNothing);
      await _capture(tester, 'side-chats-panel.png');

      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Fjord day trips')));
      await tester.pumpAndSettle();
      expect(find.text('4h'), findsOneWidget);
      expect(find.bySemanticsLabel('More thread actions'), findsOneWidget);
      await _capture(tester, 'side-chats-row-hover.png');

      await tester.tap(find.bySemanticsLabel('More thread actions'));
      await tester.pumpAndSettle();
      for (final item in ['Pin', 'Rename', 'Archive', 'Delete']) {
        expect(find.text(item), findsOneWidget);
      }
      await _capture(tester, 'side-chats-menu.png');

      // Escape closes the menu, not the panel.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsNothing);
      expect(find.text('Main chat'), findsOneWidget);
    });

    testWidgets('pin (right-click menu) moves the side chat to the top', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();

      await _rightClick(tester, 'Night train to Bergen');
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      expect(
        _top(tester, 'Night train to Bergen'),
        lessThan(_top(tester, 'Oslo hotels')),
      );
      expect(_icon(YsIcon.pin), findsNWidgets(2));
      final rows = await harness.db.loadSideChats(
        _Harness.instanceId,
        'stored-1',
      );
      expect(rows.first.sessionId, 'side-rail');

      // Unpinned, it falls back to its place by activity.
      await _rightClick(tester, 'Night train to Bergen');
      await tester.tap(find.text('Unpin'));
      await tester.pumpAndSettle();
      expect(
        _top(tester, 'Fjord day trips'),
        lessThan(_top(tester, 'Night train to Bergen')),
      );
      expect(_icon(YsIcon.pin), findsOneWidget);
    });

    testWidgets('archive drops the row and opens the main chat; restore', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      final controller = await harness.controller(tester);

      // Picking a side chat closes the panel on its header.
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fjord day trips'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'side-fjord');
      expect(find.text('Main chat'), findsNothing);
      expect(find.bySemanticsLabel('Back to main chat'), findsOneWidget);
      await _capture(tester, 'side-chat-header.png');

      // Its title pill reopens the panel.
      await tester.tap(find.bySemanticsLabel('Chats: Fjord day trips'));
      await tester.pumpAndSettle();
      await _rightClick(tester, 'Fjord day trips');
      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      expect(harness.calls('session.set_hidden'), [
        {'session_id': 'side-fjord', 'hidden': true},
      ]);
      expect(find.text('Fjord day trips'), findsNothing);
      expect(controller.state.activeThreadId, 'stored-1');

      await tester.tap(find.bySemanticsLabel('Side chat options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show archived chats'));
      await tester.pumpAndSettle();
      expect(find.text('Archived chats'), findsOneWidget);
      expect(find.text('Visa questions'), findsOneWidget);
      expect(find.text('Fjord day trips'), findsOneWidget);
      await _capture(tester, 'side-chats-archived.png');

      // An archived row opens its menu: Restore from archive.
      await tester.tap(find.text('Fjord day trips'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore from archive'));
      await tester.pumpAndSettle();
      expect(harness.calls('session.set_hidden').last, {
        'session_id': 'side-fjord',
        'hidden': false,
      });
      expect(find.text('Fjord day trips'), findsNothing);

      await tester.tap(find.bySemanticsLabel('Back to chat list'));
      await tester.pumpAndSettle();
      expect(find.text('Fjord day trips'), findsOneWidget);
      expect(
        controller.state.sideThreads.map((t) => t.id),
        contains('side-fjord'),
      );
    });

    testWidgets('rename inline: Escape cancels, Enter saves', (tester) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();

      Future<Finder> rename() async {
        await _rightClick(tester, 'Oslo hotels');
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();
        return find.byWidgetPredicate(
          (w) =>
              w is EditableText && w.focusNode.debugLabel == 'Rename side chat',
        );
      }

      // Renames of side chats (connecting titles the main chat "Bot Chat").
      Iterable<Map<String, Object?>> renames() => harness
          .calls('session.title')
          .where((c) => c['title'] != botChatTitle);

      var field = await rename();
      final editing = tester.widget<EditableText>(field);
      expect(editing.focusNode.hasFocus, isTrue);
      expect(
        editing.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 11),
      );
      await _capture(tester, 'side-chats-rename.png');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.text('Oslo hotels'), findsOneWidget);
      expect(renames(), isEmpty);

      field = await rename();
      await tester.enterText(field, 'Oslo stays');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(renames(), [
        {'session_id': 'live-side-oslo', 'title': 'Oslo stays'},
      ]);
      expect(field, findsNothing);
      expect(find.text('Oslo stays'), findsOneWidget);
    });

    testWidgets('delete asks for confirmation first', (tester) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();

      Future<void> askDelete() async {
        await _rightClick(tester, 'Night train to Bergen');
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(find.text('Delete side chat?'), findsOneWidget);
      }

      await askDelete();
      expect(
        find.text(
          'Deleting this side chat permanently removes it and cannot be '
          'undone.',
        ),
        findsOneWidget,
      );
      await _capture(tester, 'side-chats-delete.png');
      // Escape and Cancel keep it.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Delete side chat?'), findsNothing);
      await askDelete();
      await tester.tap(find.widgetWithText(YsButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete side chat?'), findsNothing);
      expect(find.text('Night train to Bergen'), findsOneWidget);
      expect(harness.calls('session.delete'), isEmpty);

      await askDelete();
      await tester.tap(find.widgetWithText(YsButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(harness.calls('session.delete'), [
        {'session_id': 'side-rail'},
      ]);
      expect(find.text('Night train to Bergen'), findsNothing);
      expect(
        (await harness.db.loadSideChats(
          _Harness.instanceId,
          'stored-1',
        )).map((r) => r.sessionId),
        isNot(contains('side-rail')),
      );
    });

    testWidgets('search replaces the list; a result opens its thread', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      final controller = await harness.controller(tester);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();

      Future<void> search(String query) async {
        await tester.enterText(_searchField, query);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
      }

      Finder inPanel(Finder finder) =>
          find.descendant(of: find.byType(SideChats), matching: finder);

      await search('oslo');
      // A side chat title, a main chat message and a side chat message
      // match; the list is gone.
      expect(inPanel(find.text('Oslo hotels')), findsOneWidget);
      expect(inPanel(find.text('Side chat')), findsOneWidget);
      expect(
        inPanel(find.text('find me flights from Lisbon to Oslo')),
        findsOneWidget,
      );
      expect(inPanel(find.text('Main chat')), findsOneWidget);
      expect(inPanel(find.textContaining('leaves Oslo S')), findsOneWidget);
      expect(inPanel(find.text('Fjord day trips')), findsNothing);
      await _capture(tester, 'side-chats-search.png');

      await tester.tap(find.bySemanticsLabel('Clear search'));
      await tester.pumpAndSettle();
      expect(inPanel(find.text('Fjord day trips')), findsOneWidget);

      await search('oslo');
      await tester.tap(inPanel(find.textContaining('leaves Oslo S')));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'side-rail');
      // The panel closed on the thread.
      expect(find.byType(SideChats), findsNothing);
    });

    testWidgets('kept visible, the panel stays after a pick and resizes', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness);
      final controller = await harness.controller(tester);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Side chat options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep chat panel visible'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Oslo hotels'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'side-oslo');
      expect(find.text('Main chat'), findsOneWidget);
      expect(find.bySemanticsLabel('Back to main chat'), findsNothing);
      expect(await harness.db.readSetting('chat_panel_pinned'), 'true');

      // Dragging the right edge resizes the panel; the width is saved.
      expect(tester.getSize(find.byType(DockedChatPanel)).width, 240);
      await tester.drag(
        find.bySemanticsLabel('Resize panel'),
        const Offset(60, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(DockedChatPanel)).width, 300);
      expect(await harness.db.readSetting('chat_panel_width'), '300.0');
    });

    testWidgets('side-by-side chat docks beside Feed; Discuss seeds main', (
      tester,
    ) async {
      final harness = await _Harness.open(sideChats: true);
      addTearDown(harness.dispose);
      await _pumpApp(tester, _desktop, harness, plugin: _feedRoutes());
      final controller = await harness.controller(tester);
      await tester.tap(find.bySemanticsLabel('Close panel'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Feed'));
      await tester.pumpAndSettle();
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);
      expect(find.byType(ThreadView), findsNothing);

      await tester.tap(find.bySemanticsLabel('Open side-by-side chat'));
      await tester.pumpAndSettle();
      // The chat (header + composer) docks at 564 px; the route stays.
      expect(tester.getSize(find.byType(ThreadView)).width, 564);
      expect(find.text('Chats'), findsOneWidget);
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);
      expect(find.bySemanticsLabel('Maximize'), findsOneWidget);
      await _capture(tester, 'side-by-side-feed.png');

      // A side chat in the column; Discuss puts the post in the main chat's
      // composer, focused, without sending it or leaving the route.
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Oslo hotels'));
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'side-oslo');
      await tester.tap(find.text('Discuss').first);
      await tester.pumpAndSettle();
      expect(controller.state.activeThreadId, 'stored-1');
      final composer = tester.widget<EditableText>(
        find.byWidgetPredicate(
          (w) => w is EditableText && w.focusNode.debugLabel == 'Message',
        ),
      );
      expect(
        composer.controller.text,
        "Let's discuss: Oslo in May\n\nFjords are thawing and the coastal "
        'ferries are back on their summer timetable.',
      );
      expect(composer.focusNode.hasFocus, isTrue);
      expect(harness.calls('prompt.submit'), isEmpty);
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Maximize'));
      await tester.pumpAndSettle();
      expect(find.byType(ThreadView), findsNothing);
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);
    });
  });

  group('browser', () {
    testWidgets('card opens the viewer; input needs Take control', (
      tester,
    ) async {
      final harness = await _Harness.open(browser: true);
      addTearDown(harness.dispose);
      final page = base64Decode(_pageJpeg);
      Map<String, Object?> state({required bool mine}) => {
        't': 'state',
        'control': mine ? 'human' : 'agent',
        'mine': mine,
        'mode': 'browser',
        'tabs': [
          {
            'id': 't1',
            'url': 'https://en.wikipedia.org/wiki/Nantes',
            'title': 'Nantes - Wikipedia',
            'active': true,
          },
          {
            'id': 't2',
            'url': 'https://example.com/',
            'title': 'Example Domain',
            'active': false,
          },
        ],
      };
      // The plugin's end of the viewer's stream: geometry and state on
      // connect, frames when the test sends them, control on request.
      final (socket, computer) = fakes();
      final sent = <Map<String, Object?>>[];
      computer.events.listen((event) {
        if (event is! TextDataReceived) return;
        final message = jsonDecode(event.text) as Map<String, Object?>;
        sent.add(message);
        switch (message['t']) {
          case 'take':
            computer.sendText(jsonEncode(state(mine: true)));
          case 'release':
            computer.sendText(jsonEncode(state(mine: false)));
        }
      });
      await _pumpApp(
        tester,
        _desktop,
        harness,
        plugin: {
          'GET /api/plugins/hermuse/computer/snapshots/b2': (_) => page,
          'GET /api/plugins/hermuse/computer/status': (_) => {
            'state': 'running',
            'detail': '',
            'control': 'agent',
            'mode': 'browser',
          },
          'POST /api/plugins/hermuse/computer/ticket': (_) => {'ticket': 't'},
        },
        computer: (uri) async {
          computer
            ..sendText(
              jsonEncode({
                't': 'geometry',
                'w': 1920,
                'h': 1080,
                'mode': 'browser',
              }),
            )
            ..sendText(jsonEncode(state(mine: false)));
          return socket;
        },
      );
      await _decodePictures(tester);

      // One card for both browser calls, done, showing the last one's
      // snapshot.
      expect(find.text('Completed · Wikipedia page titles'), findsOneWidget);
      expect(find.byType(FrameImage), findsOneWidget);
      await _capture(tester, 'browser-card.png');

      await tester.tap(find.bySemanticsLabel('Open preview'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Browser session viewer'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Take control of the browser'),
        findsOneWidget,
      );
      expect(find.text('Wikipedia page titles'), findsOneWidget);
      expect(find.text('Completed · en.wikipedia.org'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Browser window: en.wikipedia.org, Completed'),
        findsOneWidget,
      );
      // Until the first frame, the stage says what it waits for.
      expect(find.text('Preparing browser preview'), findsOneWidget);
      await _capture(tester, 'computer-viewer-loading.png');

      computer.sendBytes(page);
      await tester.pump();
      await _decodePictures(tester);
      expect(find.text('Preparing browser preview'), findsNothing);
      await _capture(tester, 'computer-viewer.png');

      // Input reaches the computer only while the user is in control.
      final canvas = find.bySemanticsLabel('Browser session canvas');
      await tester.tap(canvas);
      await tester.pump();
      expect(sent, isEmpty);

      // The agent works in the browser: its step heads the viewer, with
      // Stop.
      harness.fake
        ..emitEvent('message.start', sessionId: 'live-1')
        ..emitEvent(
          'tool.start',
          sessionId: 'live-1',
          payload: {
            'tool_id': 'b3',
            'name': 'browser_navigate',
            'args': {'url': 'https://en.wikipedia.org/wiki/Nantes'},
          },
        );
      await tester.pumpAndSettle();
      expect(find.text('Opening en.wikipedia.org'), findsOneWidget);
      expect(find.text('Working · en.wikipedia.org'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Browser window: en.wikipedia.org'),
        findsOneWidget,
      );
      await _capture(tester, 'computer-viewer-working.png');

      await tester.tap(find.bySemanticsLabel('Take control of the browser'));
      await tester.pumpAndSettle();
      expect(find.text("You're in control"), findsOneWidget);
      await _capture(tester, 'computer-viewer-control.png');
      await tester.tap(canvas);
      await tester.pump();
      expect(sent, [
        {'t': 'take'},
        {'t': 'down', 'x': 960, 'y': 540, 'b': 1},
        {'t': 'up', 'x': 960, 'y': 540, 'b': 1},
      ]);

      await tester.tap(
        find.bySemanticsLabel('Hand browser control back to the assistant'),
      );
      await tester.pumpAndSettle();
      expect(sent.last, {'t': 'release'});
      expect(find.text("You're in control"), findsNothing);

      await tester.tap(find.bySemanticsLabel('Stop'));
      await tester.pumpAndSettle();
      expect(harness.calls('session.interrupt').single['session_id'], 'live-1');
      harness.fake.emitEvent(
        'message.complete',
        sessionId: 'live-1',
        payload: {'text': '', 'status': 'interrupted'},
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Stop'), findsNothing);

      await tester.tap(find.bySemanticsLabel('Close browser session panel'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Browser session viewer'), findsNothing);
      expect(find.bySemanticsLabel('Open preview'), findsNWidgets(2));
    });

    testWidgets('a stream refused twice shows why; Retry starts over', (
      tester,
    ) async {
      final harness = await _Harness.open(browser: true);
      addTearDown(harness.dispose);
      const reason = 'Chromium did not answer on CDP within 30 s';
      var setups = 0;
      var streams = 0;
      await _pumpApp(
        tester,
        _desktop,
        harness,
        plugin: {
          'GET /api/plugins/hermuse/computer/status': (_) => {
            'state': 'running',
          },
          'POST /api/plugins/hermuse/computer/setup': (_) {
            setups++;
            return {'state': 'stopped'};
          },
          'POST /api/plugins/hermuse/computer/ticket': (_) => {'ticket': 't'},
        },
        // The plugin closes every stream: the computer cannot start.
        computer: (uri) async {
          streams++;
          final (socket, computer) = fakes();
          await computer.close(4001, reason);
          return socket;
        },
      );
      (await harness.controller(tester)).openComputer();
      await tester.pumpAndSettle();
      // One re-check with a new ticket, then the reason stays.
      expect(streams, 2);
      expect(find.text(reason), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Retry'));
      await tester.pumpAndSettle();
      expect(setups, 1);
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();
      expect(streams, 4);
      expect(find.text(reason), findsOneWidget);
    });

    testWidgets('no Docker: the command to paste on the host, with Copy', (
      tester,
    ) async {
      final harness = await _Harness.open(browser: true);
      addTearDown(harness.dispose);
      const command =
          'curl -fsSL https://get.docker.com | sudo sh && '
          'sudo usermod -aG docker admin';
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pumpApp(
        tester,
        _desktop,
        harness,
        plugin: {
          'GET /api/plugins/hermuse/computer/status': (_) => {
            'state': 'docker_missing',
            'detail': command,
          },
        },
      );
      (await harness.controller(tester)).openComputer();
      await tester.pumpAndSettle();
      expect(
        find.text('Docker is not installed on the Hermes computer.'),
        findsOneWidget,
      );
      expect(find.text(command), findsOneWidget);
      await _capture(tester, 'computer-viewer-docker.png');

      await tester.tap(find.bySemanticsLabel('Copy'));
      await tester.pump();
      expect(copied, command);
      expect(find.bySemanticsLabel('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      // The viewer keeps polling while Docker is missing.
      await tester.tap(find.bySemanticsLabel('Close browser session panel'));
      await tester.pumpAndSettle();
    });
  });

  group('plugin', () {
    testWidgets('remote gate installs Hermuse through the dashboard', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final calls = <String>[];
      // No plugin route answers until the dashboard installs it.
      final routes = <String, Object? Function(http.Request)>{};
      // Hermes does not know the plugin yet.
      routes['POST /api/dashboard/agent-plugins/hermuse/enable'] = (_) {
        calls.add('enable');
        return http.Response(
          jsonEncode({
            'detail': "Plugin 'hermuse' is not installed or bundled.",
          }),
          400,
        );
      };
      routes['POST /api/dashboard/agent-plugins/install'] = (request) {
        calls.add('install ${request.body}');
        // Hermes' scan rates the sudo Docker install "caution".
        if ((jsonDecode(request.body) as Map)['force'] != true) {
          return http.Response(
            jsonEncode({
              'detail':
                  'Security scan blocked plugin install: Requires '
                  'confirmation (caution verdict, 1 findings)\n\n'
                  'hermuse/computer/bootstrap.py:42 privilege_escalation '
                  'sudo sh',
            }),
            400,
          );
        }
        routes
          ..addAll(_feedRoutes())
          ..['POST /api/plugins/hermuse/cron/enable'] = (_) {
            calls.add('cron');
            return {'ok': true};
          }
          ..['POST /api/plugins/hermuse/computer/setup'] = (_) {
            calls.add('setup');
            return {'state': 'building', 'detail': 'Installing Docker…'};
          };
        return {'ok': true, 'plugin_name': 'hermuse', 'enabled': true};
      };
      await _pumpApp(tester, _desktop, harness, plugin: routes);
      await tester.tap(find.bySemanticsLabel('Close panel'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Feed'));
      await tester.pumpAndSettle();

      expect(find.text('Enable the Hermuse plugin'), findsOneWidget);
      await _capture(tester, 'plugin-install.png');

      await tester.tap(find.bySemanticsLabel('Install Hermuse on this Hermes'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Hermuse needs permission to install Docker with sudo on this '
          'server (Hermes flags this for review).',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('caution verdict'), findsOneWidget);
      await _capture(tester, 'plugin-install-consent.png');

      await tester.tap(find.bySemanticsLabel('Allow and install'));
      await tester.pumpAndSettle();
      const body =
          '{"identifier":"YokoSpace/hermuse-agent/hermes-plugin/hermuse",'
          '"enable":true,"force"';
      expect(calls, [
        'enable',
        'install $body:false}',
        'install $body:true}',
        'cron',
        'setup',
      ]);
      expect(find.text('Enable the Hermuse plugin'), findsNothing);
      expect(find.text('YOUR FEED PROMPT'), findsOneWidget);
    });
  });

  group('generated avatars', () {
    testWidgets('editor generates, picks and animates a portrait', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final profiles = _ProfilesFixture(harness.fake);
      final server = await _AvatarServer.open(tester);
      await _pumpApp(tester, _desktop, harness, plugin: server.routes());
      await tester.tap(find.byType(AgentSwitcher));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit agent…'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Generate avatar'));
      await tester.pumpAndSettle();
      expect(find.text('Generate portraits'), findsOneWidget);

      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is YsTextArea && w.semanticLabel == 'Describe your agent',
        ),
        'A cheerful plush fox with round glasses and a green scarf',
      );
      await tester.pump();
      await tester.tap(find.text('Generate portraits'));
      await tester.pumpAndSettle();
      expect(server.descriptions, [
        'A cheerful plush fox with round glasses and a green scarf',
      ]);
      expect(
        find.text('Generating portraits… this takes about 15 seconds.'),
        findsOneWidget,
      );
      expect(find.text('Generating…'), findsOneWidget);

      // The job finishes; the next poll brings the candidates.
      server.finishPortraits();
      await tester.pump(const Duration(seconds: 3));
      await _settleImages(tester);
      expect(find.text('Pick a portrait'), findsOneWidget);
      for (var i = 1; i <= 4; i++) {
        expect(find.bySemanticsLabel('Portrait $i'), findsOneWidget);
      }
      await _capture(tester, 'proof-avatar-generate-candidates.png');

      await tester.tap(find.bySemanticsLabel('Portrait 2'));
      await _settleImages(tester);
      expect(server.selected, 1);
      expect(
        (profiles.profiles['default']!['ui_meta']! as Map)['hermuse'],
        containsPair('avatar_id', 'custom'),
      );
      expect(find.bySemanticsLabel('Portrait 2, selected'), findsOneWidget);
      expect(find.text('Animate'), findsOneWidget);
      expect(find.text('4 animations · 28 credits'), findsOneWidget);

      await tester.tap(find.text('Animate'));
      await tester.pumpAndSettle();
      expect(server.animated, [null]);
      server.progress({
        'idle': 'done',
        'thinking': 'running',
        'replying': 'queued',
        'working': 'queued',
      });
      await tester.pump(const Duration(seconds: 3));
      await _settleImages(tester);
      for (final label in ['Done', 'Generating…', 'Queued']) {
        expect(find.text(label), findsWidgets);
      }
      expect(
        find.text(
          'You can save the agent now; the animations keep going on the '
          'server.',
        ),
        findsOneWidget,
      );
      await _capture(tester, 'proof-avatar-animate-progress.png');

      // One clip fails; only that one is generated again.
      server.progress({
        'idle': 'done',
        'thinking': 'done',
        'replying': 'done',
        'working': 'failed',
      }, finished: true);
      await tester.pump(const Duration(seconds: 3));
      await _settleImages(tester);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('1 animation · 7 credits'), findsOneWidget);
      await tester.tap(find.text('Retry failed'));
      await tester.pumpAndSettle();
      expect(server.animated.last, ['working']);

      // Saved before the clips are in.
      await tester.tap(find.text('Save agent'));
      await tester.pumpAndSettle();
      expect(find.byType(YsDialog), findsNothing);
      server.progress({'working': 'done'}, finished: true);
      await tester.pump(const Duration(seconds: 3));
      await _settleImages(tester);
      // Reduced motion (the harness): the panel shows the still portrait.
      final panelAvatar = tester.widget<YsAvatar>(
        find
            .descendant(
              of: find.byType(ProfilePanel),
              matching: find.byType(YsAvatar),
            )
            .first,
      );
      expect(panelAvatar.image, isA<MemoryImage>());
      expect(server.paths, isNot(contains(startsWith(_avatarStatesPath))));
      await _capture(tester, 'proof-avatar-custom-panel.png');
    });

    testWidgets('a new agent is created first; a refusal says why', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final profiles = _ProfilesFixture(harness.fake);
      final server = await _AvatarServer.open(tester)
        ..refuse = 'WafRejectionError: PUBLIC_ERROR_UNUSUAL_ACTIVITY';
      await _pumpApp(tester, _desktop, harness, plugin: server.routes());
      await tester.tap(find.byType(AgentSwitcher));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create agent…'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Generate avatar'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is YsTextArea && w.semanticLabel == 'Describe your agent',
        ),
        'A robot librarian',
      );
      await tester.pump();
      await tester.tap(find.text('Generate portraits'));
      await tester.pumpAndSettle();
      // Avatars belong to a profile: the agent exists before generating,
      // with the bundled portrait chosen so far.
      final created = harness.calls('profiles.create').single;
      expect(
        (profiles.profiles[created['name']]!['ui_meta']! as Map)['hermuse'],
        containsPair('avatar_id', 'noah'),
      );
      expect(
        find.text('WafRejectionError: PUBLIC_ERROR_UNUSUAL_ACTIVITY'),
        findsOneWidget,
      );
      expect(find.textContaining('HermesHttpError'), findsNothing);
      expect(find.text('Generate portraits'), findsOneWidget);
      // Saving now edits that agent instead of creating another one.
      await tester.tap(find.text('Save agent'));
      await tester.pumpAndSettle();
      expect(harness.calls('profiles.create'), hasLength(1));
      expect(find.byType(YsDialog), findsNothing);
    });

    testWidgets('without an image service the editor points to Settings', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      _ProfilesFixture(harness.fake);
      final server = await _AvatarServer.open(tester)
        ..endpoint = '';
      await _pumpApp(tester, _desktop, harness, plugin: server.routes());
      await tester.tap(find.byType(AgentSwitcher));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit agent…'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Generate avatar'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Portrait generation needs an image service. Set it up in '
          'Settings → Image generation.',
        ),
        findsOneWidget,
      );
      expect(find.text('Generate portraits'), findsNothing);
      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(YsDialog), findsNothing);
      expect(find.text('Image generation'), findsOneWidget);
      expect(
        find.text(
          'Not set up: nothing is generated until you enter an endpoint.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Settings → Image generation saves and tests the service', (
      tester,
    ) async {
      final harness = await _Harness.open();
      addTearDown(harness.dispose);
      final server = await _AvatarServer.open(tester)
        ..endpoint = '';
      await _pumpApp(
        tester,
        const Size(1938, 1062),
        harness,
        plugin: server.routes(),
      );
      await tester.tap(find.bySemanticsLabel('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      final section = find.text('Image generation');
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      Finder input(String label) => find.byWidgetPredicate(
        (w) => w is YsInputBox && w.semanticLabel == label,
      );
      await tester.enterText(input('Endpoint'), 'http://127.0.0.1:8765');
      await tester.enterText(input('Token'), 'secret-token');
      await tester.tap(find.text('Illustrate Feed posts that have no image'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(server.configPuts.single, {
        'endpoint': 'http://127.0.0.1:8765',
        'token': 'secret-token',
        'image_model': '',
        'video_model': '',
        'feed_fallback': true,
      });
      expect(find.text('Saved.'), findsOneWidget);
      expect(find.text('Token saved'), findsOneWidget);

      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      expect(find.text('Reachable · 120 credits'), findsOneWidget);
      await tester.ensureVisible(find.text('Test'));
      await tester.pumpAndSettle();
      await _capture(tester, 'proof-settings-image-generation.png');

      server.statusError = 'WafRejectionError: PUBLIC_ERROR_UNUSUAL_ACTIVITY';
      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Not reachable: WafRejectionError: PUBLIC_ERROR_UNUSUAL_ACTIVITY',
        ),
        findsOneWidget,
      );

      // Saving again without a token keeps the stored one.
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(server.configPuts.last.containsKey('token'), isFalse);
    });

    for (final reduced in [true, false]) {
      testWidgets('a custom avatar ${reduced ? 'stays still' : 'animates'} '
          '${reduced ? 'with' : 'without'} reduced motion', (tester) async {
        final server = await _AvatarServer.open(tester)
          ..portrait = true
          ..states = {for (final s in customAvatarStates) s};
        const chat = ChatState(
          agentName: 'Fox',
          threads: [],
          activeThreadId: '',
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              restClientProvider.overrideWith(
                (ref, _) => HermesRestClient(
                  server.client(),
                  baseUrl: Uri.parse('https://hermes.example.com'),
                ),
              ),
            ],
            child: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: const Directionality(
                textDirection: TextDirection.ltr,
                child: YsTheme(
                  palette: YsPalette.dark,
                  child: Center(
                    child: AgentPortrait(
                      instanceId: 'vps',
                      profile: 'fox',
                      avatarId: 'custom',
                      size: 100,
                      chat: chat,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        // The bundled stand-in until the bytes are in.
        expect(
          tester.widget<YsAvatar>(find.byType(YsAvatar)).image,
          isA<AssetImage>(),
        );
        await _settleImages(tester);
        expect(
          tester.widget<YsAvatar>(find.byType(YsAvatar)).image,
          isA<MemoryImage>(),
        );
        // Connecting maps to the idle clip when motion is allowed.
        expect(
          server.paths.where(
            (p) => p.startsWith('/api/plugins/hermuse/avatar/'),
          ),
          reduced
              ? ['/api/plugins/hermuse/avatar/portrait']
              : ['$_avatarStatesPath/idle'],
        );
      });
    }
  });
}

const _avatarStatesPath = '/api/plugins/hermuse/avatar/states';

/// Lets image bytes arrive and decode (real async work), then settles.
Future<void> _settleImages(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// The plugin's media and avatar routes, with a scripted generation run.
final class _AvatarServer {
  _AvatarServer._(this._images);

  /// Four small portraits drawn for the candidates; the second one is the
  /// portrait once picked.
  static Future<_AvatarServer> open(WidgetTester tester) async {
    final images = await tester.runAsync(
      () => Future.wait([for (var i = 0; i < 4; i++) _portraitPng(i)]),
    );
    return _AvatarServer._(images!);
  }

  final List<Uint8List> _images;
  static const _root = '/api/plugins/hermuse';

  String endpoint = 'http://127.0.0.1:8765';
  bool hasToken = false;
  bool feedFallback = false;
  String? statusError;

  /// Refuses portrait generation with this reason (HTTP 502).
  String? refuse;
  bool portrait = false;
  Set<String> states = {};
  Map<String, Object?>? job;
  int _version = 0;
  int? selected;
  final descriptions = <String>[];
  final animated = <List<String>?>[];
  final configPuts = <Map<String, Object?>>[];
  final paths = <String>[];

  Map<String, Object?> get _config => {
    'provider': 'contentflow',
    'endpoint': endpoint,
    'has_token': hasToken,
    'image_model': '',
    'video_model': '',
    'feed_fallback': feedFallback,
    'from_env': false,
  };

  Map<String, Object?> get _avatar => {
    'portrait_url': portrait ? '$_root/avatar/portrait' : null,
    'states': {for (final s in states) s: '$_root/avatar/states/$s'},
    'job': job,
    'updated_at': '2026-10-04T10:00:0${_version % 10}Z',
  };

  void finishPortraits() => job = {
    ...job!,
    'status': 'done',
    'candidates': [
      for (var i = 0; i < 4; i++) '$_root/avatar/candidates/j1/$i',
    ],
  };

  /// Moves the animation job to [clips]; done clips join the avatar.
  void progress(Map<String, String> clips, {bool finished = false}) {
    states.addAll([
      for (final MapEntry(:key, :value) in clips.entries)
        if (value == 'done') key,
    ]);
    _version++;
    job = {...job!, 'states': clips, 'status': finished ? 'done' : 'running'};
  }

  MockClient client() => MockClient((request) async {
    final route = routes()['${request.method} ${request.url.path}'];
    if (route == null) return http.Response('{"detail":"Not Found"}', 404);
    return switch (route(request)) {
      final http.Response response => response,
      final Uint8List bytes => http.Response.bytes(bytes, 200),
      final body => http.Response(jsonEncode(body), 200),
    };
  });

  Map<String, Object? Function(http.Request)> routes() {
    Map<String, Object?> body(http.Request r) =>
        jsonDecode(r.body) as Map<String, Object?>;
    Object? record(String path, Object? Function() answer) {
      paths.add(path);
      return answer();
    }

    return {
      'GET $_root/media/config': (_) => _config,
      'PUT $_root/media/config': (r) {
        final put = body(r);
        configPuts.add(put);
        endpoint = '${put['endpoint']}';
        if (put['token'] case final String token) hasToken = token.isNotEmpty;
        if (put['feed_fallback'] case final bool on) feedFallback = on;
        return _config;
      },
      'GET $_root/media/status': (_) => {
        'configured': endpoint.isNotEmpty,
        'reachable': statusError == null,
        'credits': statusError == null ? 120 : null,
        'video_cost': 7,
        'error': statusError,
      },
      'GET $_root/avatar': (_) => _avatar,
      'POST $_root/avatar/portrait': (r) {
        if (refuse case final reason?) {
          return http.Response(jsonEncode({'detail': reason}), 502);
        }
        descriptions.add('${body(r)['description']}');
        return job = {
          'id': 'j1',
          'kind': 'portrait',
          'status': 'running',
          'candidates': <String>[],
          'states': <String, String>{},
        };
      },
      'GET $_root/avatar/jobs/j1': (_) => job,
      'GET $_root/avatar/jobs/j2': (_) => job,
      'POST $_root/avatar/select': (r) {
        selected = body(r)['candidate']! as int;
        portrait = true;
        states = {};
        _version++;
        return _avatar;
      },
      'POST $_root/avatar/animate': (r) {
        final requested = (body(r)['states'] as List?)?.cast<String>();
        animated.add(requested);
        return job = {
          'id': 'j2',
          'kind': 'animate',
          'status': 'running',
          'candidates': <String>[],
          'states': {
            for (final s in requested ?? customAvatarStates) s: 'queued',
          },
        };
      },
      for (var i = 0; i < 4; i++)
        'GET $_root/avatar/candidates/j1/$i': (r) =>
            record(r.url.path, () => _images[i]),
      'GET $_root/avatar/portrait': (r) =>
          record(r.url.path, () => _images[selected ?? 1]),
      for (final s in customAvatarStates)
        'GET $_root/avatar/states/$s': (r) =>
            record(r.url.path, () => _images[selected ?? 1]),
    };
  }
}

/// A small drawn character (head, eyes, glasses, scarf) on a light
/// backdrop, one colourway per [variant].
Future<Uint8List> _portraitPng(int variant) async {
  const side = 192.0;
  const backdrops = [0xFFF3EDE2, 0xFFE6F0EA, 0xFFEAE8F4, 0xFFF4E6E6];
  const furs = [0xFFE07B39, 0xFFB86B3A, 0xFFD9893F, 0xFFC65F2E];
  const scarves = [0xFF2F7D4F, 0xFF3C8D5A, 0xFF25694A, 0xFF4E9A63];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  Paint fill(int color) => Paint()..color = Color(color);
  canvas
    ..drawRect(const Rect.fromLTWH(0, 0, side, side), fill(backdrops[variant]))
    ..drawOval(const Rect.fromLTWH(36, 140, 120, 90), fill(furs[variant]))
    ..drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(52, 128, 88, 22),
        const Radius.circular(10),
      ),
      fill(scarves[variant]),
    )
    ..drawPath(
      Path()
        ..moveTo(52, 70)
        ..lineTo(60, 28 + variant * 3)
        ..lineTo(84, 56)
        ..moveTo(140, 70)
        ..lineTo(132, 28 + variant * 3)
        ..lineTo(108, 56),
      fill(furs[variant]),
    )
    ..drawCircle(const Offset(96, 92), 46, fill(furs[variant]))
    ..drawOval(const Rect.fromLTWH(74, 98, 44, 32), fill(0xFFFFF4E8));
  final rim = Paint()
    ..color = const Color(0xFF2B2B2B)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3;
  for (final x in [78.0, 114.0]) {
    canvas
      ..drawCircle(Offset(x, 86), 6, fill(0xFF2B2B2B))
      ..drawCircle(Offset(x, 86), 13, rim);
  }
  canvas
    ..drawLine(const Offset(91, 86), const Offset(101, 86), rim)
    ..drawCircle(const Offset(96, 106), 5, fill(0xFF2B2B2B));
  final image = await recorder.endRecording().toImage(
    side.toInt(),
    side.toInt(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

final class _ProfilesFixture {
  _ProfilesFixture(FakeHermesTransport transport) {
    transport
      ..on('profiles.list', (_) => {'profiles': profiles.values.toList()})
      ..on(
        'profiles.describe',
        (params) => {
          'name': params['name'],
          'soul': prompts[params['name']],
          'model': <String, Object?>{},
        },
      )
      ..on('profiles.create', (params) {
        final name = params['name']! as String;
        prompts[name] = params['soul']! as String;
        profiles[name] = {'name': name, 'path': '/profiles/$name'};
        return {
          'ok': true,
          'name': name,
          'path': '/profiles/$name',
          'soul_written': true,
          'mirrored': <String, Object?>{},
        };
      })
      ..on('profiles.configure', (params) {
        if (failNextConfigure) {
          failNextConfigure = false;
          return {
            'ok': false,
            'applied': {'soul': false, 'ui_meta': false},
          };
        }
        final name = params['name']! as String;
        if (params['soul'] case final String soul) prompts[name] = soul;
        profiles[name]!['ui_meta'] = params['ui_meta'];
        return {
          'ok': true,
          'applied': {'soul': true, 'ui_meta': true},
        };
      });
  }

  bool failNextConfigure = false;
  final prompts = <String, String>{'default': 'Original independent SOUL'};
  final profiles = <String, Map<String, Object?>>{
    'default': {
      'name': 'default',
      'path': '/profiles/default',
      'is_default': true,
    },
  };
}

/// Test app wiring: one instance, memory DB/secrets, scripted transport.
final class _Harness {
  static const goodPassword = 'new-password';

  _Harness._(this.db, this.fake, this.ref);

  static const instanceId = 'vps';

  final HermuseDatabase db;
  final FakeHermesTransport fake;
  final ThreadRef ref;

  /// Transcripts of the side chats seeded by [open] (`sideChats: true`).
  static const _sideTranscripts = {
    'side-oslo': (
      'Oslo hotels',
      [
        {'role': 'user', 'text': 'Where should we stay in Oslo?', 'row_id': 21},
        {
          'role': 'assistant',
          'text': 'Grünerløkka is lively; Frogner is calmer, near the park.',
          'row_id': 22,
        },
      ],
    ),
    'side-fjord': (
      'Fjord day trips',
      [
        {
          'role': 'user',
          'text': 'Best fjord day trip from Bergen?',
          'row_id': 41,
        },
        {
          'role': 'assistant',
          'text':
              'Norway in a Nutshell: train, Flåm railway and a fjord cruise.',
          'row_id': 42,
        },
      ],
    ),
    'side-rail': (
      'Night train to Bergen',
      [
        {
          'role': 'user',
          'text': 'Is there a night train to Bergen?',
          'row_id': 31,
        },
        {
          'role': 'assistant',
          'text':
              'Yes: the Bergen line leaves Oslo S at 23:25, arriving 07:43.',
          'row_id': 32,
        },
      ],
    ),
  };

  /// Main chat of [open] (`browser: true`): one turn with two browser calls.
  static const _browserTranscript = [
    {
      'role': 'user',
      'text':
          'Open example.com, then the Nantes page on Wikipedia, and tell '
          'me both titles.',
      'row_id': 1,
    },
    {
      'role': 'tool',
      'name': 'browser_navigate',
      'tool_call_id': 'b1',
      'row_id': 2,
    },
    {
      'role': 'tool',
      'name': 'browser_navigate',
      'tool_call_id': 'b2',
      'row_id': 3,
    },
    {
      'role': 'assistant',
      'text': 'They are “Example Domain” and “Nantes - Wikipedia”.',
      'row_id': 4,
    },
  ];

  /// [sideChats] seeds side chats of the main chat (one pinned, one
  /// archived) and caches the Bergen transcript for search; [browser]
  /// makes the main chat [_browserTranscript].
  static Future<_Harness> open({
    bool sideChats = false,
    bool browser = false,
  }) async {
    final db = openMemoryDatabase();
    final instance = HermesInstance(
      id: instanceId,
      label: 'VPS',
      kind: InstanceKind.remote,
      baseUrl: Uri.parse('https://hermes.example.com'),
      auth: AuthMethod.password,
    );
    await db.saveInstances([instance], primaryId: instanceId);
    await db.writeSetting(
      'active_thread',
      '{"instance_id":"$instanceId","session_id":"stored-1"}',
    );
    if (sideChats) {
      final now = DateTime.now();
      int ago(Duration age) => now.subtract(age).millisecondsSinceEpoch;
      SessionRow row(
        String id,
        String title,
        Duration age, {
        String? parentId = 'stored-1',
        Duration? pinned,
        bool archived = false,
      }) => SessionRow(
        instanceId: instanceId,
        profile: 'default',
        sessionId: id,
        title: title,
        parentId: parentId,
        updatedAt: ago(age),
        archived: archived,
        pinnedAt: pinned == null ? null : ago(pinned),
      );
      for (final session in [
        row(
          'stored-1',
          'Trip planning',
          const Duration(minutes: 1),
          parentId: null,
        ),
        row(
          'side-oslo',
          'Oslo hotels',
          const Duration(minutes: 3),
          pinned: const Duration(hours: 1),
        ),
        row('side-fjord', 'Fjord day trips', const Duration(hours: 4)),
        row('side-rail', 'Night train to Bergen', const Duration(days: 3)),
        row(
          'side-visa',
          'Visa questions',
          const Duration(days: 9),
          archived: true,
        ),
      ]) {
        await db.upsertSession(session);
      }
      await db.cacheTranscript(instanceId, 'side-rail', [
        for (final m in _sideTranscripts['side-rail']!.$2)
          MessageRow(
            instanceId: instanceId,
            profile: 'default',
            sessionId: 'side-rail',
            messageId: 'row-${m['row_id']}',
            author: m['role'] == 'user' ? 'user' : 'agent',
            bodyText: m['text']! as String,
            createdAt: m['row_id']! as int,
          ),
      ]);
    }
    final fake = FakeHermesTransport()
      ..on(
        'profiles.list',
        (_) => {
          'profiles': [
            {
              'name': 'default',
              'path': '/profiles/default',
              'is_default': true,
            },
          ],
        },
      )
      ..on('session.resume', (params) {
        final id = params['session_id']! as String;
        if (id == 'stored-new') {
          return {
            'session_id': 'live-new',
            'message_count': 0,
            'messages': const [],
            'info': const <String, Object?>{},
          };
        }
        if (_sideTranscripts[id] case (final title, final messages)) {
          return {
            'session_id': 'live-$id',
            'message_count': messages.length,
            'info': {'title': title},
            'messages': messages,
          };
        }
        assert(id == 'stored-1');
        if (browser) {
          return {
            'session_id': 'live-1',
            'message_count': _browserTranscript.length,
            'info': {'title': 'Wikipedia page titles'},
            'messages': _browserTranscript,
          };
        }
        return {
          'session_id': 'live-1',
          'message_count': 4,
          'info': {'title': 'Trip planning'},
          'messages': [
            {
              'role': 'user',
              'text': 'find me flights from Lisbon to Oslo',
              'row_id': 1,
            },
            {
              'role': 'assistant',
              'text': 'On it — searching direct flights.',
              'reasoning': 'The user wants direct flights; check carriers.',
              'row_id': 2,
            },
            {
              'role': 'tool',
              'name': 'web_search',
              'tool_call_id': 't0',
              'context': 'flights LIS OSL direct',
              'row_id': 3,
            },
            {
              'role': 'assistant',
              'text': 'Here are direct flights I found.',
              'row_id': 4,
            },
          ],
        };
      })
      ..on('prompt.submit', (_) => const <String, Object?>{})
      ..on('session.interrupt', (_) => {'status': 'interrupted'})
      ..on(
        'session.create',
        (_) => {
          'session_id': 'live-new',
          'stored_session_id': 'stored-new',
          'message_count': 0,
          'messages': const [],
          'info': const <String, Object?>{},
        },
      )
      ..on('session.list', (_) => const {'sessions': []})
      ..on(
        'session.set_hidden',
        (params) => {'hidden': params['hidden'], 'session_key': 'k'},
      )
      ..on('session.close', (_) => {'closed': true})
      ..on('session.delete', (params) => {'deleted': params['session_id']})
      ..on('session.title', (params) => {'title': params['title']});
    return _Harness._(
      db,
      fake,
      const ThreadRef(instanceId: instanceId, sessionId: 'stored-1'),
    );
  }

  Future<void> dispose() async {
    await fake.close();
    await db.close();
  }

  /// The chat controller the app opened for [ref].
  Future<ChatController> controller(WidgetTester tester) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HermuseApp)),
    );
    return container.read(chatSessionProvider(ref).future);
  }

  /// Parameters of the scripted [method] calls, in order.
  List<Map<String, Object?>> calls(String method) => [
    for (final call in fake.calls)
      if (call.method == method) call.params,
  ];
}

/// Desktop viewport of the side chat captures (wide reference width).
const _desktop = Size(1440, 900);

/// Vertical position of [text] (row order).
double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

Finder _icon(YsIcon icon) =>
    find.byWidgetPredicate((w) => w is YsIconWidget && w.icon == icon);

/// The chats panel search field.
Finder get _searchField => find.descendant(
  of: find.byType(SideChats),
  matching: find.byType(EditableText),
);

/// Opens the thread actions menu of the row titled [title] (right-click).
Future<void> _rightClick(WidgetTester tester, String title) async {
  await tester.tap(
    find.text(title),
    buttons: kSecondaryMouseButton,
    kind: ui.PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

/// Hermuse plugin REST for Feed: prompt, two posts, reactions.
Map<String, Object? Function(http.Request)> _feedRoutes() {
  Map<String, Object?> post(String id, String title, String body) => {
    'id': id,
    'title': title,
    'topic': 'travel',
    'body': body,
    'sources': <String>[],
    'file': 'feed/$id.md',
    'created_at': '2026-09-27',
    'reactions': <String, String>{},
  };
  final posts = [
    post(
      'p1',
      'Oslo in May',
      'Fjords are thawing and the coastal ferries are back on their summer '
          'timetable.',
    ),
    post(
      'p2',
      'The Bergen line at night',
      'A sleeper cabin beats an early flight: dinner in Oslo, breakfast in '
          'Bergen.',
    ),
  ];
  return {
    'GET /api/plugins/hermuse/files': (_) => {'files': <Object?>[]},
    'GET /api/plugins/hermuse/files/FEED_PROMPT.md': (_) => {
      'name': 'FEED_PROMPT.md',
      'content': 'Travel ideas for Norway: trains over flights.',
    },
    'GET /api/plugins/hermuse/feed': (_) => {'posts': posts},
    'POST /api/plugins/hermuse/feed/p1/react': (_) => {
      ...posts.first,
      'reactions': {'discuss': 'now'},
    },
  };
}

/// Pumps the app at [size] with [harness] overrides, settling animations.
///
/// Wraps the app in a keyed [RepaintBoundary] so [_capture] grabs full-app
/// pixels rather than a nested boundary.
final _captureKey = GlobalKey();

Future<void> _pumpApp(
  WidgetTester tester,
  Size size,
  _Harness harness, {
  http.Client? httpClient,
  Map<String, Object? Function(http.Request)>? plugin,
  WebSocketConnector? computer,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  // Motion selection has a focused test above. Keep interaction screenshots
  // deterministic and allow pumpAndSettle with the looping avatar assets.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _captureKey,
      child: ProviderScope(
        overrides: [
          hermuseDatabaseProvider.overrideWithValue(harness.db),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          // A (re)opened connection starts healthy, like a new socket.
          transportFactoryProvider.overrideWithValue((_) async {
            if (harness.fake.currentState == ConnectionState.error) {
              harness.fake.setState(ConnectionState.ready);
            }
            return _SharedTransport(harness.fake);
          }),
          // No socket can open in widget tests: the trial connection accepts
          // exactly [_Harness.goodPassword].
          trialConnectProvider.overrideWithValue((instance, secrets) async {
            final password = await secrets.read(
              instance.id,
              SecretKeys.password,
            );
            if (password != _Harness.goodPassword) {
              throw const HermesAuthFailed(
                'Invalid credentials',
                statusCode: 401,
              );
            }
          }),
          if (httpClient != null)
            httpClientProvider.overrideWithValue(httpClient),
          // Hermuse plugin REST (`'METHOD /path'`), for every profile: JSON,
          // image bytes, or a ready [http.Response]; other routes answer 404.
          if (plugin != null)
            restClientProvider.overrideWith(
              (ref, _) => HermesRestClient(
                MockClient((request) async {
                  final route = plugin['${request.method} ${request.url.path}'];
                  if (route == null) {
                    return http.Response('{"detail":"Not Found"}', 404);
                  }
                  return switch (route(request)) {
                    final http.Response response => response,
                    final Uint8List bytes => http.Response.bytes(
                      bytes,
                      200,
                      headers: const {'content-type': 'image/jpeg'},
                    ),
                    final body => http.Response.bytes(
                      utf8.encode(jsonEncode(body)),
                      200,
                      headers: const {'content-type': 'application/json'},
                    ),
                  };
                }),
                baseUrl: Uri.parse('https://hermes.example.com'),
              ),
            ),
          // The computer's stream, on [computer]'s fake sockets.
          if (computer != null)
            computerClientProvider(_Harness.instanceId).overrideWith(
              (ref) async => ComputerClient(
                await ref.watch(restClientProvider(_Harness.instanceId).future),
                connect: computer,
              ),
            ),
        ],
        child: const HermuseApp(),
      ),
    ),
  );
  // Asset images decode off the fake-async zone; wait for the avatar so
  // captures show it.
  await tester.runAsync(
    () => precacheImage(hermuseAvatar, tester.element(find.byType(HermuseApp))),
  );
  await tester.pumpAndSettle();
}

/// Lets [FrameImage]s decode their pictures: engine work that takes real
/// time, each step resumed on a pump.
Future<void> _decodePictures(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

/// A 64×36 JPEG of a browser window (tab strip, address bar, article).
const _pageJpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQY'
    'GBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYa'
    'KCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAAR'
    'CAAkAEADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAA'
    'AgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkK'
    'FhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWG'
    'h4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl'
    '5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREA'
    'AgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYk'
    'NOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOE'
    'hYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
    '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDxWC3VIlWREZh1OM0zzbT0T/vj/wCtX2z4'
    '10Dw/wCH/DN5qemeAdK1m7g2bLG3sI98u51U4xGx4BLdDwPxryz/AISyX/o31/8AwBP/AMi1'
    'VxHzpctbugERRWznO0j+lVti/wDPVPyP+FfSn/CWS/8ARvr/APgCf/kWj/hLJf8Ao31//AE/'
    '/ItAHzXsX/nqn5H/AAo2L/z1T8j/AIV9e/Dmax8Va3PY6x8H7bw9bx27TLdXVgu12DKAg3QI'
    'MkMT1/hPFejf8IP4T/6FjQv/AAXxf/E0rgfAEdq0q5R0Izjv/hT/ALDL/eT8zX35/wAIP4T/'
    'AOhY0L/wXxf/ABNH/CD+E/8AoWNC/wDBfF/8TRcLGlrv/IKnyEb7vD2r3I+8P+Wa/M34dOva'
    'uT+X/njZ/wDhLXX/AMVXYatDJcafLFAm+RsYX7S9vnkf8tEBYfh16d653+x9R/59P/LjvP8A'
    '4ikMo/L/AM8bP/wlrr/4qj5f+eNn/wCEtdf/ABVXv7H1H/n0/wDLjvP/AIij+x9R/wCfT/y4'
    '7z/4ii4FH5f+eNn/AOEtdf8AxVcP8TNcvtG/s3+zvscXneZv/wCJEbfONmP9cG3dT93GO/UV'
    '6pY6EHhJv/tkMu7hYdZupQR65JXnrxj8a84+Nvhm7l/sX+xrPVb7HneZh57rZ/q8feLbc8+m'
    'ce1d2WqEsTFVLW1322Zz4q6pNx3/AOCedf8ACca7/wA97P8A8F9v/wDG69r+Ceq3eseFbq4v'
    '2iaVb14wY4UiGAkZ6IAO55614R/wifiL/oAat/4Byf4V7n8DNPvdN8JXcOo2dxaTNfO4SeJo'
    '2K+XGM4I6cH8q9nNaeHjh26aje62scODlUdT3m7HolFFFfMHrBRRRQAUUUUAFFFFAH//2Q==';

/// Captures the current app pixels to `.artifacts/flutter/[fileName]`.
Future<void> _capture(WidgetTester tester, String fileName) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = File('${_artifactsDir.path}/$fileName')
      ..parent.createSync(recursive: true);
    await out.writeAsBytes(bytes!.buffer.asUint8List());
    if (kDebugMode) {
      debugPrint('wrote ${out.path}');
    }
  });
}

/// Absolute path of the workspace root: walk up from this test file.
String _packageRoot() {
  var dir = File(Platform.script.toFilePath()).parent;
  while (dir.path != dir.parent.path) {
    if (File('${dir.path}/pubspec.yaml').existsSync() &&
        Directory('${dir.path}/packages/yellow_stick_ui').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void _runScreenshotTest({
  required String testerName,
  required Size size,
  required String fileName,
}) {
  testWidgets('screenshot $testerName', (tester) async {
    final harness = await _Harness.open();
    addTearDown(harness.dispose);
    await _pumpApp(tester, size, harness);
    await _capture(tester, fileName);
  });
}

Future<void> _loadInter(String workspaceRoot) async {
  Future<ByteData> font(String name) async {
    final bytes = await File(
      '$workspaceRoot/packages/yellow_stick_ui/fonts/$name',
    ).readAsBytes();
    return ByteData.sublistView(bytes);
  }

  // TextStyles using `package: 'yellow_stick_ui'` resolve this family.
  final packaged = FontLoader('packages/yellow_stick_ui/Inter')
    ..addFont(font('Inter-Regular.ttf'))
    ..addFont(font('Inter-Medium.ttf'))
    ..addFont(font('Inter-SemiBold.ttf'));
  await packaged.load();
}

Future<void> _loadEmojiFallback() async {
  const candidates = [
    '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf',
    '/usr/share/fonts/truetype/google-fonts/SANS_SERIF/NotoColorEmoji-Regular.ttf',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (file.existsSync()) {
      final loader = FontLoader('Noto Color Emoji')
        ..addFont(
          (() async => ByteData.sublistView(await file.readAsBytes()))(),
        );
      await loader.load();
      return;
    }
  }
}

/// `<workspace root>/.artifacts/flutter`, whatever directory the tests run
/// from (package dir under `flutter test`, root under `melos`).
final Directory _artifactsDir = () {
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('\nworkspace:')) {
      return Directory('${dir.path}/.artifacts/flutter');
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('No pub workspace root above ${Directory.current.path}');
    }
    dir = parent;
  }
}();

/// The harness fake behind every (re)opened connection: closing a
/// connection (invalidate, sign-in) must not close the scripted fake.
final class _SharedTransport implements HermesTransport {
  _SharedTransport(this._fake);
  final FakeHermesTransport _fake;

  @override
  ConnectionState get currentState => _fake.currentState;

  @override
  Stream<ConnectionState> get state => _fake.state;

  @override
  Object? get lastError => _fake.lastError;

  @override
  Stream<HermesEvent> get events => _fake.events;

  @override
  Future<R> call<P extends JsonObject, R extends Object>(
    HermesMethod<P, R> method,
    P params,
  ) => _fake.call(method, params);

  @override
  void onServerRequest(ServerRequestHandler handler) =>
      _fake.onServerRequest(handler);

  @override
  void redeliverServerRequest(
    String id,
    String method,
    Map<String, Object?> params,
  ) => _fake.redeliverServerRequest(id, method, params);

  @override
  Future<void> close() async {}
}
