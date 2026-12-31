import assetSmoke from './AssetSmoke.test';
import sseSmoke from './SseSmoke.test';
import retryTest from './Retry.test';
import endpointTest from './Endpoint.test';
import sseParserTest from './SseParser.test';
import icuTest from './Icu.test';
import datesTest from './Dates.test';
import decodeTest from './Decode.test';
import modelDisplayTest from './ModelDisplay.test';
import sessionTest from './Session.test';
import netTest from './Net.test';
import sseTransportTest from './SseTransport.test';
import realBackendSmoke from './RealBackendSmoke.test';
import realThreadSmoke from './RealThreadSmoke.test';
import inboxProjectionTest from './InboxProjection.test';
import hotLocaleTest from './HotLocale.test';
import queryCacheTest from './QueryCache.test';
import rosterStreamTest from './RosterStream.test';
import saveControllerTest from './SaveController.test';
import rosterRealtimeTest from './RosterRealtime.test';
import threadReducerTest from './ThreadReducer.test';
import threadRenderTest from './ThreadRender.test';
import markdownFixtureTest from './MarkdownFixture.test';
import messageTextTest from './MessageText.test';
import threadWindowTest from './ThreadWindow.test';
import threadStreamTest from './ThreadStream.test';
import threadRealtimeTest from './ThreadRealtime.test';
import consentGateTest from './ConsentGate.test';
import attachmentsTest from './Attachments.test';
import artifactsTest from './Artifacts.test';
import approvalsTest from './Approvals.test';
import integrationsTest from './Integrations.test';
import pluginSkillsTest from './PluginSkills.test';
import voiceTest from './Voice.test';
import voiceHostedTest from './VoiceHosted.test';
import dictationLifecycleTest from './DictationLifecycle.test';
import voiceClipTest from './VoiceClip.test';
import deviceSpeechTest from './DeviceSpeech.test';
import clipPlayerTest from './ClipPlayer.test';
import voiceSettingsTest from './VoiceSettings.test';
import signInViewTest from './SignInView.test';
import groupRulesTest from './GroupRules.test';
import groupWriteTest from './GroupWrite.test';
import modelConnectTest from './ModelConnect.test';
import modelWriteTest from './ModelWrite.test';
import modelAdvancedTest from './ModelAdvanced.test';
import modelAccountTest from './ModelAccount.test';
import spaceSelectionTest from './SpaceSelection.test';
import spaceSwitchTest from './SpaceSwitch.test';
import messageQuoteTest from './MessageQuote.test';
import cameraCaptureTest from './CameraCapture.test';
import outboxTest from './Outbox.test';
import marketTest from './Market.test';
import routinesTest from './Routines.test';
import botManagementTest from './BotManagement.test';
import focusPromptTest from './FocusPrompt.test';
import b06bTest from './B06b.test';
import computerTest from './Computer.test';
import computerSettingsTest from './ComputerSettings.test';
import b09aTest from './B09a.test';

export default function testsuite() {
  // Pure-logic fixture replays: no network, no device state.
  retryTest();
  endpointTest();
  sseParserTest();
  icuTest();
  datesTest();
  decodeTest();
  modelDisplayTest();
  inboxProjectionTest();
  b09aTest();
  signInViewTest();
  threadReducerTest();
  threadRenderTest();
  markdownFixtureTest();
  messageTextTest();
  threadWindowTest();
  hotLocaleTest();
  // M8: the group rules' contract-generated default name and the member decode (pure).
  groupRulesTest();
  focusPromptTest();
  // M9: the model connection ports' fixture replay (pure).
  modelConnectTest();
  // B1: the quote sheet's text, cap, offer rule and send body (pure), then the server loop.
  messageQuoteTest();
  // B2: the camera capture's contract over a scripted picker (pure).
  cameraCaptureTest();
  // B3: the disk outbox against the fixture server — parking, replay, classification, sessions.
  outboxTest();
  // Device storage and transport: need the fixture server (scripts/spike-sse-server.mjs,
  // ports 8787 and 8788) reachable at 10.0.2.2.
  assetSmoke();
  sessionTest();
  netTest();
  sseTransportTest();
  sseSmoke();
  queryCacheTest();
  rosterStreamTest();
  saveControllerTest();
  threadStreamTest();
  threadRealtimeTest();
  consentGateTest();
  attachmentsTest();
  // B02: Files pagination/versions/deletion and markup replies against the fixture.
  artifactsTest();
  // B03: approval scopes, modes, rules, MCP decisions and rich ask states against the fixture.
  approvalsTest();
  // B04a: integrations, managed OAuth, sources, MCP detail and app_connect controllers.
  integrationsTest();
  // B04b: plugin preview/parts, skill directory search and SKILL.md CRUD against the fixture.
  pluginSkillsTest();
  rosterRealtimeTest();
  // M8: the group create/update writes against the fixture server.
  groupWriteTest();
  // M9 and B01: connection, settings, role, chat, CLI and OAuth writes against the fixture.
  modelWriteTest();
  modelAdvancedTest();
  modelAccountTest();
  // M14: the market reads and install write against the fixture server.
  marketTest();
  // B05: routines, drafts, triggers, runs and the market-install enable loop.
  routinesTest();
  // B06a: bot CRUD, profile/settings, access, email, memory, work, export and group titles.
  botManagementTest();
  // B06b: templates, sharing, readable market configuration and cross-Space archives.
  b06bTest();
  // B08a: computer boot, screen, lease, mode, disk and card writes against the fixture.
  computerTest();
  // B08b: account size, paired-device HTTP and global recovery.
  computerSettingsTest();
  // M10 A1: the selected Space's persistence, isolation and stale-Space recovery.
  spaceSelectionTest();
  // M10 A2: the switch's claim, proof read, rollback and retry against the fixture server.
  spaceSwitchTest();
  // Opt-in real-backend smokes; skip loudly without -s realBase.
  realBackendSmoke();
  realThreadSmoke();
  // M7: the voice ports' fixture replay (pure), then the hosted loop against the fixture server.
  voiceTest();
  voiceHostedTest();
  // M7 review round 2: the dictation lifecycles and send semantics, both paths.
  dictationLifecycleTest();
  // M7 review round 4: the recording, the device synthesizer and the clip player on scripted
  // hardware, then the Voice settings store against the fixture server.
  voiceClipTest();
  deviceSpeechTest();
  clipPlayerTest();
  voiceSettingsTest();
}
