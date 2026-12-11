/*
 * Copyright (C) 2022 Lightstreamer Srl
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
import 'package:test/test.dart';
import 'package:lightstreamer_flutter_client/lightstreamer_client_web.dart';
import './utils.dart';

void main() {
  const host = "http://127.0.0.1:8080";
  late Expectations exps;
  late MpnDevice device;
  late MpnSubscription sub;
  late LightstreamerClient client;
  late BaseDeviceListener devListener;
  late BaseMpnSubscriptionListener subListener;
  LightstreamerClient.setLoggerProvider(ConsoleLoggerProvider(ConsoleLogLevel.WARN));

  for (var transport in ["WS-STREAMING", "HTTP-STREAMING", "HTTP-POLLING", "WS-POLLING"]) { 

    group(transport, () {

      setUp(() {
        exps = Expectations();
        client = LightstreamerClient(host, "TEST");
        /* create an Android device */
        device = MpnDevice(getFreshToken(), "com.lightstreamer.demo.android.stocklistdemo", "Google");
        devListener = BaseDeviceListener();
        device.addListener(devListener);
        /* create notification descriptor */
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();
        /* create MPN subscription */
        sub = MpnSubscription("MERGE");
        sub.setDataAdapter("COUNT");
        sub.setItems(["count"]);
        sub.setFields(["count"]);
        sub.setNotificationFormat(descriptor);
        subListener = BaseMpnSubscriptionListener();
        sub.addListener(subListener);

        client.connectionOptions.setForcedTransport(transport);
        if (transport.endsWith("POLLING")) {
          client.connectionOptions.setIdleTimeout(0);
          client.connectionOptions.setPollingInterval(100);
        }
      });

      Future<void> cleanup() {
        if (client.getStatus() != "DISCONNECTED" && client.getMpnSubscriptions(null).isNotEmpty) {
          devListener._onSubscriptionsUpdated = () => exps.signal("onSubscriptionsUpdated ${client.getMpnSubscriptions(null).length}");
          client.unsubscribeMpnSubscriptions("ALL");
          return exps.until("onSubscriptionsUpdated 0");
        } else {
          return Future.value();
        }
      }

      tearDown(() async {
        await cleanup();
        client.disconnect();
        // js.Browser.getLocalStorage().clear();
      });

      /**
       * Verifies that the client registers to the MPN module.
       */
      test('register', () async {
        devListener._onRegistered = () => exps.signal("onRegistered");
        devListener._onStatusChanged = (status, ts) => exps.signal("onStatusChanged $status");
        client.connect();
        client.registerForMpn(device);
        await exps.value("onStatusChanged REGISTERED");
        await exps.value("onRegistered");
        assertEqual("REGISTERED", device.getStatus());
        assertTrue(device.isRegistered());
        assertFalse(device.isSuspended());
        assertTrue(device.getStatusTimestamp() >= 0);
        assertEqual("Google", device.getPlatform());
        assertEqual("com.lightstreamer.demo.android.stocklistdemo", device.getApplicationId());
        assertNotNull(device.getDeviceId());
      });

      /**
       * Verifies that when the registration fails the device listener is notified.
       */
      test('register error', () async {
        device = MpnDevice(getFreshToken(), "unknwon.app", "Google");
        devListener = BaseDeviceListener();
        device.addListener(devListener);
        devListener._onRegistrationFailed = (code, msg) => exps.signal('onRegistrationFailed $code $msg');
        client.connect();
        client.registerForMpn(device);
        await exps.value("onRegistrationFailed 43 MPN invalid application ID");
      });

      /**
       * Verifies that the client subscribes to an MPN item.
       */
      test('subscribe', () async {
        subListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onSubscription = () => exps.signal("onSubscription");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        await exps.value("onSubscription");
        assertTrue(sub.isActive());
        assertTrue(sub.isSubscribed());
        assertFalse(sub.isTriggered());
        assertEqual("SUBSCRIBED", sub.getStatus());
        assertTrue(sub.getStatusTimestamp() >= 0);
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();
        var expectedFormat = descriptor;
        var actualFormat = sub.getNotificationFormat();
        assertEqual(expectedFormat, actualFormat);
        assertNull(sub.getTriggerExpression());
        assertEqual("COUNT", sub.getDataAdapter());
        assertNull(sub.getRequestedBufferSize());
        assertNull(sub.getRequestedMaxFrequency());
        assertEqual("MERGE", sub.getMode());
        assertEqual(["count"], sub.getItems());
        assertEqual(["count"], sub.getFields());
        assertNotNull(sub.getSubscriptionId());
      });

      /**
       * Verifies that, when the client modifies an active subscription, the changes
       * are propagated back to the subscription.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client subscribes to an item</li>
       * <li>the changes are propagated back to the original subscription</li>
       * </ul>
       */
      test('subscribe modify', () async {
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onPropertyChanged = (prop) {
          switch (prop) {
          case "trigger": exps.signal("trigger ${sub.getActualTriggerExpression()}");
          case "notification_format": exps.signal("format ${sub.getActualNotificationFormat()}");
          }
        };
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onSubscription");
        assertNull(sub.getActualTriggerExpression());
        assertNull(sub.getActualNotificationFormat());

        sub.setTriggerExpression("0<1");
        assertEqual("0<1", sub.getTriggerExpression());
        await exps.until("trigger 0<1");
        sub.setNotificationFormat(FirebaseMpnBuilder().setTitle("my_title_2").build());
        assertEqual("{\"webpush\":{\"notification\":{\"title\":\"my_title_2\"}}}", sub.getNotificationFormat());
        await exps.until("format {\"webpush\":{\"notification\":{\"title\":\"my_title_2\"}}}");
      });

      /**
       * Verifies that, when the client modifies an active subscription, the changes
       * are propagated back to the subscription.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client subscribes to an item</li>
       * <li>the changes are propagated back to the original subscription</li>
       * </ul>
       */
      test('subscribe onModification', () async {
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onModification = () => exps.signal("onModification");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onSubscription");
        assertNull(sub.getActualTriggerExpression());
        assertNull(sub.getActualNotificationFormat());

        sub.setTriggerExpression("0<1");
        assertEqual("0<1", sub.getTriggerExpression());
        await exps.value("onModification");

        sub.setNotificationFormat(FirebaseMpnBuilder().setTitle("my_title_2").build());
        assertEqual("{\"webpush\":{\"notification\":{\"title\":\"my_title_2\"}}}", sub.getNotificationFormat());
        await exps.value("onModification");
      });

      /**
       * Verifies that, when the client modifies a TRIGGERED subscription, the state changes to SUBSCRIBED.
       */
      test('subscribe modify reactivate', () async {
        subListener._onStatusChanged = (status, _) => exps.signal("onStatusChanged $status");
        client.connect();
        client.registerForMpn(device);
        sub.setTriggerExpression("true"); // so we are sure that the item becomes triggered
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        await exps.value("onStatusChanged TRIGGERED");
        assertEqual("true", sub.getActualTriggerExpression());

        sub.setTriggerExpression("false");
        await exps.value("onStatusChanged SUBSCRIBED");
        assertEqual("false", sub.getActualTriggerExpression());
      });

      /**
       * Verifies that, when a matching activation updates an active subscription, the changes
       * are propagated back to the subscription.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client subscribes to an item</li>
       * <li>the client creates a copy of the subscription</li>
       * <li>the client modifies a few parameters of the copy</li>
       * <li>the client activates the copy with the same matching parameters</li>
       * <li>the changes are propagated back to the original subscription</li>
       * </ul>
       */
      test('subscribe modify coalesce', () async {
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onPropertyChanged = (prop) {
          switch (prop) {
          case "notification_format": exps.signal("format ${sub.getActualNotificationFormat()}");
          }
        };
        var subCopy = MpnSubscription("MERGE");
        subCopy.setDataAdapter("COUNT");
        subCopy.setItems(["count"]);
        subCopy.setFields(["count"]);
        subCopy.setNotificationFormat(FirebaseMpnBuilder().setTitle("my_title_2").build());
        var subCopyListener = BaseMpnSubscriptionListener();
        subCopy.addListener(subCopyListener);
        subCopyListener._onSubscription = () => exps.signal("onSubscription copy");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onSubscription");
        client.subscribeMpn(subCopy);
        await exps.until("onSubscription copy");
        await exps.until('format {"webpush":{"notification":{"title":"my_title_2"}}}');
        assertEqual("{\"webpush\":{\"notification\":{\"title\":\"my_title\",\"body\":\"my_body\",\"icon\":\"my_icon\"}}}", sub.getNotificationFormat());

        final subscriptionId = sub.getSubscriptionId();
        assertNotNull(subscriptionId);
        assertEqual(subscriptionId, subCopy.getSubscriptionId());
        assertEqual(1, client.getMpnSubscriptions("ALL").length);
        assertTrue(sub == client.findMpnSubscription(sub.getSubscriptionId()!));
      });

      /**
       * Verifies that, when the subscription fails, the subscription listener is notified.
       */
      test('subscribe error', () async {
        sub.setDataAdapter("unknown.adapter");
        subListener._onSubscriptionError = (code, msg) => exps.signal('onSubscriptionError $code $msg');
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onSubscriptionError 17 Data Adapter not found");
      });

      /**
       * Verifies that the client unsubscribes from an MPN item.
       */
      test('unsubscribe', () async {
        subListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onUnsubscription = () => exps.signal("onUnsubscription");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        await exps.value("onSubscription");
        assertEqual("SUBSCRIBED", sub.getStatus());
        client.unsubscribeMpn(sub);
        await exps.value("onStatusChanged UNKNOWN");
        await exps.value("onUnsubscription");
        assertEqual("UNKNOWN", sub.getStatus());
      });

      /**
       * Verifies that the client unsubscribes from multiple MPN items.
       */
      test('unsubscribe onMultipleUnsubscriptions', () async {
        subListener._onSubscription = () => exps.signal("onSubscription");
        devListener._onMultipleUnsubscriptions = () => exps.signal("onMultipleUnsubscriptions");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onSubscription");

        client.unsubscribeMpnSubscriptions(null);
        await exps.value("onMultipleUnsubscriptions");
      });

      /**
       * Verifies that the client unsubscribes from multiple MPN items.
       */
      test('unsubscribe empty onMultipleUnsubscriptions', () async {
        devListener._onRegistered = () => exps.signal("onRegistered");
        devListener._onMultipleUnsubscriptions = () => exps.signal("onMultipleUnsubscriptions");
        client.connect();
        client.registerForMpn(device);
        await exps.value("onRegistered");

        client.unsubscribeMpnSubscriptions(null);
        await exps.value("onMultipleUnsubscriptions");
      });

      /**
       * Verifies that the client doesn't send a subscription request if an unsubscription request follows immediately.
       */
      test('fast unsubscription', () async {
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onUnsubscription = () => exps.signal("onUnsubscription");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        client.unsubscribeMpn(sub);
        // await exps.value("onSubscription");
        // await exps.value("onUnsubscription");
        // must not fire any listeners
      });

      /**
       * Verifies that the client unsubscribes from all the subscribed items.
       */
      test('unsubscribe filter subscribed', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();

        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        var sub1Listener = BaseMpnSubscriptionListener();
        sub1.addListener(sub1Listener);
        sub1Listener._onSubscription = () => exps.signal("onSubscription sub1");
        sub1Listener._onUnsubscription = () => exps.signal("onUnsubscription sub1");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        // this expression is always true because the counter is >= 0
        sub2.setTriggerExpression("Integer.parseInt(\${count}) > -1");
        var sub2Listener = BaseMpnSubscriptionListener();
        sub2.addListener(sub2Listener);
        sub2Listener._onTriggered = () => exps.signal("onTriggered sub2");
        sub2Listener._onUnsubscription = () => exps.signal("onUnsubscription sub2");

        client.registerForMpn(device);
        client.subscribeMpn(sub1);
        client.connect();
        await exps.value("onSubscription sub1");
        client.subscribeMpn(sub2);
        await exps.value("onTriggered sub2");
        var subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(1, subscribedLs.length);
        assertEqual(sub1, subscribedLs[0]);

        var triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(1, triggeredLs.length);
        assertEqual(sub2, triggeredLs[0]);

        var allLs = client.getMpnSubscriptions("ALL");
        assertEqual(2, allLs.length);

        client.unsubscribeMpnSubscriptions("SUBSCRIBED");
        await exps.value("onUnsubscription sub1");
        subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(0, subscribedLs.length);

        triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(1, triggeredLs.length);
        assertEqual(sub2, triggeredLs[0]);

        allLs = client.getMpnSubscriptions("ALL");
        assertEqual(1, allLs.length);
        assertEqual(sub2, allLs[0]);

        client.unsubscribeMpnSubscriptions(null);
        await exps.value("onUnsubscription sub2");
        assertEqual(0, client.getMpnSubscriptions("ALL").length);
      });

      /**
       * Verifies that the client unsubscribes from all the triggered items.
       */
      test('unsubscribe filter triggered', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();

        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        var sub1Listener = BaseMpnSubscriptionListener();
        sub1.addListener(sub1Listener);
        sub1Listener._onSubscription = () => exps.signal("onSubscription sub1");
        sub1Listener._onUnsubscription = () => exps.signal("onUnsubscription sub1");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        // this expression is always true because the counter is >= 0
        sub2.setTriggerExpression("Integer.parseInt(\${count}) > -1");
        var sub2Listener = BaseMpnSubscriptionListener();
        sub2.addListener(sub2Listener);
        sub2Listener._onTriggered = () => exps.signal("onTriggered sub2");
        sub2Listener._onUnsubscription = () => exps.signal("onUnsubscription sub2");

        client.registerForMpn(device);
        client.subscribeMpn(sub1);
        client.connect();
        await exps.value("onSubscription sub1");
        client.subscribeMpn(sub2);
        await exps.value("onTriggered sub2");

        var subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(1, subscribedLs.length);
        assertEqual(sub1, subscribedLs[0]);

        var triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(1, triggeredLs.length);
        assertEqual(sub2, triggeredLs[0]);

        var allLs = client.getMpnSubscriptions("ALL");
        assertEqual(2, allLs.length);

        client.unsubscribeMpnSubscriptions("TRIGGERED");
        await exps.value("onUnsubscription sub2");
        subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(1, subscribedLs.length);
        assertEqual(sub1, subscribedLs[0]);

        triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(0, triggeredLs.length);

        allLs = client.getMpnSubscriptions("ALL");
        assertEqual(1, allLs.length);
        assertEqual(sub1, allLs[0]);

        client.unsubscribeMpnSubscriptions(null);
        await exps.value("onUnsubscription sub1");
        assertEqual(0, client.getMpnSubscriptions("ALL").length);
      });

      /**
       * Verifies that the client unsubscribes from all the triggered items.
       */
      test('unsubscribe filter all', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();

        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        var sub1Listener = BaseMpnSubscriptionListener();
        sub1.addListener(sub1Listener);
        sub1Listener._onSubscription = () => exps.signal("onSubscription sub1");
        sub1Listener._onUnsubscription = () => exps.signal("onUnsubscription");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        // this expression is always true because the counter is >= 0
        sub2.setTriggerExpression("Integer.parseInt(\${count}) > -1");
        var sub2Listener = BaseMpnSubscriptionListener();
        sub2.addListener(sub2Listener);
        sub2Listener._onTriggered = () => exps.signal("onTriggered sub2");
        sub2Listener._onUnsubscription = () => exps.signal("onUnsubscription");

        client.registerForMpn(device);
        client.subscribeMpn(sub1);
        client.connect();
        await exps.value("onSubscription sub1");
        client.subscribeMpn(sub2);
        await exps.value("onTriggered sub2");

        var subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(1, subscribedLs.length);
        assertEqual(sub1, subscribedLs[0]);

        var triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(1, triggeredLs.length);
        assertEqual(sub2, triggeredLs[0]);

        var allLs = client.getMpnSubscriptions("ALL");
        assertEqual(2, allLs.length);

        client.unsubscribeMpnSubscriptions("ALL");
        await exps.value("onUnsubscription");
        await exps.value("onUnsubscription");
        subscribedLs = client.getMpnSubscriptions("SUBSCRIBED");
        assertEqual(0, subscribedLs.length);

        triggeredLs = client.getMpnSubscriptions("TRIGGERED");
        assertEqual(0, triggeredLs.length);

        allLs = client.getMpnSubscriptions("ALL");
        assertEqual(0, allLs.length);
      });

      /**
       * Verifies that a subscription can start in state TRIGGERED.
       */
      test('trigger 1', () async {
        subListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onTriggered = () => exps.signal("onTriggered");
        client.connect();
        client.registerForMpn(device);
        // this expression is always true because the counter is >= 0
        sub.setTriggerExpression("Integer.parseInt(\${count}) > -1");
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        await exps.value("onStatusChanged TRIGGERED");
        await exps.value("onTriggered");
        assertTrue(sub.isTriggered());
        assertEqual("TRIGGERED", sub.getStatus());
        assertTrue(sub.getStatusTimestamp() > 0);
      });

      /**
       * Verifies that, when the triggering condition holds, the subscription becomes TRIGGERED.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client subscribes to an item</li>
       * <li>the client modifies the subscription adding a trigger</li>
       * <li>the trigger fires on the server</li>
       * <li>the client method onTriggered is notified</li>
       * </ul>
       */
      test('trigger 2', () async {
        subListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onTriggered = () => exps.signal("onTriggered");
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        await exps.value("onSubscription");
        // this expression is always true because the counter is >= 0
        sub.setTriggerExpression("Integer.parseInt(\${count}) > -1");
        await exps.value("onStatusChanged TRIGGERED");
        await exps.value("onTriggered");
        assertTrue(sub.isTriggered());
        assertEqual("TRIGGERED", sub.getStatus());
        assertTrue(sub.getStatusTimestamp() > 0);
      });

      /**
       * Verifies that the two subscription objects become subscribed.
       */
      test('double subscription', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();

        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        var sub1Listener = BaseMpnSubscriptionListener();
        sub1.addListener(sub1Listener);
        sub1Listener._onSubscription = () => exps.signal("onSubscription sub1");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        sub2.setTriggerExpression("1==1");
        var sub2Listener = BaseMpnSubscriptionListener();
        sub2.addListener(sub2Listener);
        sub2Listener._onSubscription = () => exps.signal("onSubscription sub2");

        client.registerForMpn(device);
        client.connect();
        client.subscribeMpn(sub1);
        await exps.value("onSubscription sub1");
        client.subscribeMpn(sub2);
        await exps.value("onSubscription sub2");
        assertEqual(2, client.getMpnSubscriptions(null).length);
        assertFalse(sub1.getSubscriptionId() == sub2.getSubscriptionId());
      });

      /**
       * Verifies that the MPN subscriptions are preserved upon disconnection.
       * <p>
       * The scenario exercised is the following:
       * <ul>
       * <li>the client subscribes to two items</li>
       * <li>the client disconnects</li>
       * <li>the client reconnects</li>
       * <li>the server sends to the client the data about the two subscriptions</li>
       * </ul>
       */
      test('double subscription disconnect', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();
        
        devListener._onSubscriptionsUpdated = () => exps.signal("onSubscriptionsUpdated ${client.getMpnSubscriptions("SUBSCRIBED").length}");
        /*
        * NB the following trigger conditions are always false because
        * the counter value is always bigger than zero.
        */
        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        sub1.setTriggerExpression("Integer.parseInt(\${count}) < -1");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        sub2.setTriggerExpression("Integer.parseInt(\${count}) < -2");

        client.registerForMpn(device);
        client.connect();

        await exps.value("onSubscriptionsUpdated 0");
        client.subscribeMpn(sub1);
        await exps.value("onSubscriptionsUpdated 1");
        client.subscribeMpn(sub2);
        await exps.value("onSubscriptionsUpdated 2");

        client.disconnect();
        client.connect();
        await exps.value("onSubscriptionsUpdated 2");
        assertFalse(sub1.getSubscriptionId() == sub2.getSubscriptionId());
      });

      test('status change', () async {
        subListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        client.connect();
        client.registerForMpn(device);
        assertEqual("UNKNOWN", sub.getStatus());
        client.subscribeMpn(sub);
        assertEqual("ACTIVE", sub.getStatus());
        await exps.value("onStatusChanged ACTIVE");
        await exps.value("onStatusChanged SUBSCRIBED");
        assertEqual("SUBSCRIBED", sub.getStatus());

        client.unsubscribeMpn(sub);
        await exps.value("onStatusChanged UNKNOWN");
        assertEqual("UNKNOWN", sub.getStatus());
      });

      /**
       * Verifies that {@code onSubscriptionsUpdated} is notified even if the snapshot doesn't contain any subscriptions.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client registers to MPN module</li>
       * <li>SUBS adapter publishes an empty snapshot</li>
       * <li>{@code onSubscriptionsUpdated} is fired</li>
       * </ul>
       */
      test('onSubscriptionsUpdated empty', () async {
        devListener._onSubscriptionsUpdated = () => exps.signal("onSubscriptionsUpdated");
        client.connect();
        client.registerForMpn(device);
        await exps.value("onSubscriptionsUpdated");
        assertEqual(0, client.getMpnSubscriptions("ALL").length);
      });

      /**
       * Verifies that {@code onSubscriptionsUpdated} is notified when the cached subscriptions change.
       * <p>
       * The following scenario is exercised:
       * <ul>
       * <li>the client subscribes to two MPN items</li>
       * <li>when MPNOK is received, {@code onSubscriptionsUpdated} is fired</li>
       * <li>the client disconnects</li>
       * <li>the client reconnects</li>
       * <li>when SUBS adapter publishes the two previous MPN items, {@code onSubscriptionsUpdated} is fired</li>
       * <li>the client unsubscribes from the two items</li>
       * <li>when DELETE is received, {@code onSubscriptionsUpdated} is fired</li>
       * </ul>
       */
      test('onSubscriptionsUpdated', () async {
        var descriptor = FirebaseMpnBuilder()
          .setTitle("my_title")
          .setBody("my_body")
          .setIcon("my_icon")
          .build();
        
        devListener._onSubscriptionsUpdated = () => exps.signal("onSubscriptionsUpdated ${client.getMpnSubscriptions("ALL").length}");
        /*
        * NB the following trigger conditions are always false because
        * the counter value is always bigger than zero.
        */
        var sub1 = MpnSubscription("MERGE");
        sub1.setDataAdapter("COUNT");
        sub1.setItems(["count"]);
        sub1.setFields(["count"]);
        sub1.setNotificationFormat(descriptor);
        sub1.setTriggerExpression("Integer.parseInt(\${count}) < -1");

        var sub2 = MpnSubscription("MERGE");
        sub2.setDataAdapter("COUNT");
        sub2.setItems(["count"]);
        sub2.setFields(["count"]);
        sub2.setNotificationFormat(descriptor);
        sub2.setTriggerExpression("Integer.parseInt(\${count}) < -2");

        client.registerForMpn(device);
        client.connect();
        await exps.value("onSubscriptionsUpdated 0");
        client.subscribeMpn(sub1);
        await exps.value("onSubscriptionsUpdated 1");
        client.subscribeMpn(sub2);
        await exps.value("onSubscriptionsUpdated 2");
        
        client.disconnect();
        client.connect();
        await exps.value("onSubscriptionsUpdated 2");
        client.unsubscribeMpn(sub1);
        await exps.value("onSubscriptionsUpdated 1");
        client.unsubscribeMpn(sub2);
        await exps.value("onSubscriptionsUpdated 0");
      });

      test('unsubscribe error', () async {
        subListener._onSubscriptionError  = (code, msg) => exps.signal('onSubscriptionError $code $msg');
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        client.unsubscribeMpn(sub);
        await exps.value("onSubscriptionError 55 The request was discarded because the operation could not be completed");
      });

      test('set trigger error', () async {
        devListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onModificationError = (code, msg, prop) => exps.signal('onModificationError $code $msg ($prop)');
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged REGISTERED");
        await exps.value("onSubscription");
        sub.setTriggerExpression("1==2");
        client.disconnect();
        await exps.value("onStatusChanged UNKNOWN");
        await exps.value("onModificationError 54 The request was aborted because the operation could not be completed (trigger)");
        
        client.connect();
        await exps.value("onStatusChanged REGISTERED");
      });

      test('set notification error', () async {
        devListener._onStatusChanged = (status, ts) => exps.signal('onStatusChanged $status');
        subListener._onSubscription = () => exps.signal("onSubscription");
        subListener._onModificationError = (code, msg, prop) => exps.signal('onModificationError $code $msg ($prop)');
        client.connect();
        client.registerForMpn(device);
        client.subscribeMpn(sub);
        await exps.value("onStatusChanged REGISTERED");
        await exps.value("onSubscription");
        sub.setNotificationFormat("{}");
        client.disconnect();
        await exps.value("onStatusChanged UNKNOWN");
        await exps.value("onModificationError 54 The request was aborted because the operation could not be completed (notification_format)");
        client.connect();
        await exps.value("onStatusChanged REGISTERED");
      });

    }); // group
  } // for each group

  test('firebase builder', () {
    var builder = FirebaseMpnBuilder();
    var format = builder
      .setTitle("TITLE")
      .setBody("BODY")
      .setIcon("ICON")
      .setHeaders({"h":"H"})
      .setData({"d":"D"})
      .build();
    assertEqual("{\"webpush\":{\"notification\":{\"title\":\"TITLE\",\"body\":\"BODY\",\"icon\":\"ICON\"},\"headers\":{\"h\":\"H\"},\"data\":{\"d\":\"D\"}}}", format);
    assertEqual({"h":"H"}, builder.getHeaders());
    assertEqual({"d":"D"}, builder.getData());
  });

  test('safari builder', () {
    var builder = SafariMpnBuilder(); 
    var format = builder
      .setTitle("TITLE")
      .setBody("BODY")
      .setAction("ACTION")
      .setUrlArguments(["a1", "a2"])
      .build();
    assertEqual("{\"aps\":{\"alert\":{\"title\":\"TITLE\",\"body\":\"BODY\",\"action\":\"ACTION\"},\"url-args\":[\"a1\",\"a2\"]}}", format);
    assertEqual(["a1", "a2"], builder.getUrlArguments());
  });
  
} // main

class BaseDeviceListener extends MpnDeviceListener {
  void Function()? _onMultipleUnsubscriptions;
  @override
  void onMultipleUnsubscriptions() => _onMultipleUnsubscriptions?.call();
  void Function()? _onSubscriptionsUpdated;
  @override
  void onSubscriptionsUpdated() => _onSubscriptionsUpdated?.call();
  void Function()? _onRegistered;
  @override
  void onRegistered() => _onRegistered?.call();
  void Function(String, int)? _onStatusChanged;
  @override
  void onStatusChanged(String status, int ts) => _onStatusChanged?.call(status, ts);
  void Function(int, String)? _onRegistrationFailed;
  @override
  void onRegistrationFailed(int code, String msg) => _onRegistrationFailed?.call(code, msg);
}

class BaseMpnSubscriptionListener extends MpnSubscriptionListener {
  void Function()? _onModification;
  @override
  void onModification() => _onModification?.call();
  void Function()? _onSubscription;
  @override
  void onSubscription() => _onSubscription?.call();
  void Function(String, int)? _onStatusChanged;
  @override
  void onStatusChanged(String status, int ts) => _onStatusChanged?.call(status, ts);
  void Function(String)? _onPropertyChanged;
  @override
  void onPropertyChanged(String property) => _onPropertyChanged?.call(property);
  void Function(int, String)? _onSubscriptionError;
  @override
  void onSubscriptionError(int code, String msg) => _onSubscriptionError?.call(code, msg);
  void Function()? _onUnsubscription;
  @override
  void onUnsubscription() => _onUnsubscription?.call();
  void Function()? _onTriggered;
  @override
  void onTriggered() => _onTriggered?.call();
  void Function(int, String, String)? _onModificationError;
  @override
  void onModificationError(int code, String msg, String prop) => _onModificationError?.call(code, msg, prop);
}

String getFreshToken() {
  return 'devtok ${DateTime.now().millisecondsSinceEpoch}';
}