package com.agentcloud.worker;

import com.agentcloud.agent.AgentProviderRegistry;
import com.agentcloud.agent.providers.LocalCliProviderConfig;
import com.agentcloud.agent.providers.BuiltinAgentProviders;
import com.agentcloud.engine.router.WorkerRegistry;
import com.agentcloud.model.Task;
import com.agentcloud.runtime.ActiveContext;
import com.agentcloud.runtime.TaskRuntimeContext;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.StringReader;
import java.io.StringWriter;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.lang.reflect.Method;
import java.lang.reflect.Constructor;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class CodexAppServerWorkerExecutorTest {

    @TempDir
    Path tempDir;

    @Test
    void supportsCodexOnly() {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

        assertTrue(executor.supports("codex", null));
        assertEquals(false, executor.supports("cursor", null));
    }

    @Test
    void missingBinaryReturnsFailedMetadataWithoutThrowing() {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        String original = System.getProperty(propertyKey);
        String originalRunDir = System.getProperty(runDirKey);
        String originalMode = System.getProperty(modeKey);
        System.setProperty(propertyKey, "definitely-missing-codex-binary-for-test");
        System.setProperty(runDirKey, tempDir.resolve("provider-runs").toString());
        System.clearProperty(modeKey);
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");

            assertEquals("failed", result.executionStatus());
            assertEquals("provider_app_server", result.metadata().get("execution_backend"));
            assertEquals("codex", result.metadata().get("provider_id"));
            assertEquals("definitely-missing-codex-binary-for-test", result.metadata().get("cli_binary"));
            assertEquals("codex_json_rpc", result.metadata().get("provider_output_parser"));
            assertEquals("provider_not_installed", result.metadata().get("provider_failure_class"));
            assertTrue(result.metadata().get("provider_failure_reason").toString()
                .contains("definitely-missing-codex-binary-for-test"));
            assertEquals(false, result.metadata().get("provider_retryable"));
            assertTrue(Files.exists(Path.of(result.metadata().get("provider_run_dir").toString())));
            assertTrue(Files.exists(Path.of(result.metadata().get("provider_prompt_path").toString())));
            assertTrue(Files.exists(Path.of(result.metadata().get("provider_event_log_path").toString())));
            assertTrue(Files.exists(Path.of(result.metadata().get("provider_last_message_path").toString())));
            assertTrue(Files.exists(Path.of(result.metadata().get("provider_run_metadata_path").toString())));
        } finally {
            if (original == null) {
                System.clearProperty(propertyKey);
            } else {
                System.setProperty(propertyKey, original);
            }
            if (originalRunDir == null) {
                System.clearProperty(runDirKey);
            } else {
                System.setProperty(runDirKey, originalRunDir);
            }
            if (originalMode == null) {
                System.clearProperty(modeKey);
            } else {
                System.setProperty(modeKey, originalMode);
            }
        }
    }

    @Test
    void execJsonModeRunsCodexExecAndReadsLastMessageRunFiles() throws Exception {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        String maxDurationKey = "agentcloud.providers.codex.turn_max_duration_ms";
        String original = System.getProperty(propertyKey);
        String originalRunDir = System.getProperty(runDirKey);
        String originalMode = System.getProperty(modeKey);
        String originalMaxDuration = System.getProperty(maxDurationKey);
        Path cli = fakeCodexExecJsonCli();
        System.setProperty(propertyKey, cli.toString());
        System.setProperty(runDirKey, tempDir.resolve("codex-exec-json-runs").toString());
        System.setProperty(modeKey, "exec_json");
        System.setProperty(maxDurationKey, "901000");
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");

            assertEquals("completed", result.executionStatus());
            assertEquals("provider_native_cli_json", result.metadata().get("execution_backend"));
            assertEquals("codex_exec_json", result.metadata().get("provider_output_parser"));
            assertEquals(901_000L, result.metadata().get("provider_turn_max_duration_ms"));
            assertEquals("session_exec_json_test", result.metadata().get("provider_session_id"));
            assertEquals("codex exec json result", result.outputText().trim());
            assertTrue(Path.of(result.metadata().get("provider_prompt_path").toString()).toFile().isFile());
            assertTrue(Files.readString(Path.of(result.metadata().get("provider_event_log_path").toString()))
                .contains("session_exec_json_test"));
            assertEquals("codex exec json result",
                Files.readString(Path.of(result.metadata().get("provider_last_message_path").toString())).trim());
            assertTrue(result.metadata().get("cli_command_preview").toString().contains("exec --no-alt-screen --json -o"));
            assertTrue(result.metadata().get("cli_command_preview").toString().contains("--json -o"));
        } finally {
            if (original == null) {
                System.clearProperty(propertyKey);
            } else {
                System.setProperty(propertyKey, original);
            }
            if (originalRunDir == null) {
                System.clearProperty(runDirKey);
            } else {
                System.setProperty(runDirKey, originalRunDir);
            }
            if (originalMode == null) {
                System.clearProperty(modeKey);
            } else {
                System.setProperty(modeKey, originalMode);
            }
            if (originalMaxDuration == null) {
                System.clearProperty(maxDurationKey);
            } else {
                System.setProperty(maxDurationKey, originalMaxDuration);
            }
        }
    }

    @Test
    void execJsonFailureKeepsExecJsonParserMetadata() throws Exception {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        String maxDurationKey = "agentcloud.providers.codex.turn_max_duration_ms";
        Map<String, String> originals = snapshotProperties(propertyKey, runDirKey, modeKey, maxDurationKey);
        Path cli = fakeFailingCodexExecJsonCli();
        System.setProperty(propertyKey, cli.toString());
        System.setProperty(runDirKey, tempDir.resolve("codex-exec-json-failure-runs").toString());
        System.setProperty(modeKey, "exec_json");
        System.setProperty(maxDurationKey, "902000");
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");

            assertEquals("failed", result.executionStatus());
            assertEquals("provider_native_cli_json", result.metadata().get("execution_backend"));
            assertEquals("codex_exec_json", result.metadata().get("provider_output_parser"));
            assertEquals(902_000L, result.metadata().get("provider_turn_max_duration_ms"));
            assertEquals(7, result.metadata().get("exit_code"));
            assertTrue(result.metadata().get("provider_error").toString().contains("codex exec json failed"));
        } finally {
            restoreProperties(originals);
        }
    }

    @Test
    void appServerKeepsCompletedTurnWhenProviderProcessStaysAlive() {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        String original = System.getProperty(propertyKey);
        String originalRunDir = System.getProperty(runDirKey);
        String originalMode = System.getProperty(modeKey);
        try {
            Path cli = fakeStickyCodexAppServerCli();
            System.setProperty(propertyKey, cli.toString());
            System.setProperty(runDirKey, tempDir.resolve("sticky-codex-app-server-runs").toString());
            System.clearProperty(modeKey);

            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");

            assertEquals("completed", result.executionStatus());
            assertEquals("sticky app-server result", result.outputText().trim());
            assertEquals("thread_sticky_app_server", result.metadata().get("provider_thread_id"));
            assertEquals(180_000L, result.metadata().get("provider_activity_timeout_ms"));
            assertEquals(180_000L, result.metadata().get("provider_turn_activity_timeout_ms"));
            String commandPreview = result.metadata().get("cli_command_preview").toString();
            assertTrue(commandPreview.contains("app-server --listen stdio://"));
            assertEquals(false, commandPreview.contains("--no-alt-screen"));
            assertEquals(null, result.metadata().get("provider_error"));
        } catch (Exception e) {
            throw new AssertionError(e);
        } finally {
            if (original == null) {
                System.clearProperty(propertyKey);
            } else {
                System.setProperty(propertyKey, original);
            }
            if (originalRunDir == null) {
                System.clearProperty(runDirKey);
            } else {
                System.setProperty(runDirKey, originalRunDir);
            }
            if (originalMode == null) {
                System.clearProperty(modeKey);
            } else {
                System.setProperty(modeKey, originalMode);
            }
        }
    }

    @Test
    @SuppressWarnings("unchecked")
    void appServerRecordsTokenUsageLedgerFromUsageNotification() {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        Map<String, String> originals = snapshotProperties(propertyKey, runDirKey, modeKey);
        try {
            Path cli = fakeTokenUsageCodexAppServerCli();
            System.setProperty(propertyKey, cli.toString());
            System.setProperty(runDirKey, tempDir.resolve("token-usage-codex-runs").toString());
            System.clearProperty(modeKey);
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");
            assertEquals("completed", result.executionStatus());
            assertEquals(1234L, ((Number) result.metadata().get("provider_total_tokens")).longValue());
            // 投影层写 agent_runs.metadata.token_usage 用的是 result.tokenUsage()，这里必须同口径带出真值。
            assertEquals(1234, result.tokenUsage());
            Map<String, Object> usage = (Map<String, Object>) result.metadata().get("provider_token_usage");
            assertEquals(1234L, ((Number) usage.get("total_tokens")).longValue());
            assertEquals(1000L, ((Number) usage.get("input_tokens")).longValue());
            assertEquals(200L, ((Number) usage.get("cached_input_tokens")).longValue());
            assertEquals(234L, ((Number) usage.get("output_tokens")).longValue());
            assertEquals(34L, ((Number) usage.get("reasoning_output_tokens")).longValue());
            assertTrue(result.metadata().get("provider_protocol_trace").toString()
                .contains("thread/tokenUsage/updated"));
        } catch (Exception e) {
            throw new AssertionError(e);
        } finally {
            restoreProperties(originals);
        }
    }

    @Test
    void appServerErrorAfterPartialOutputReturnsPartialTimeoutAndKeepsOutput() throws Exception {
        String propertyKey = "agentcloud.providers.codex.path";
        String runDirKey = "agentcloud.provider_runs.dir";
        String modeKey = "agentcloud.providers.codex.execution_mode";
        String partialKey = "agentcloud.providers.codex.partial_timeout_min_output_chars";
        Map<String, String> originals = snapshotProperties(propertyKey, runDirKey, modeKey, partialKey);
        Path cli = fakePartialThenRpcErrorCodexAppServerCli();
        System.setProperty(propertyKey, cli.toString());
        System.setProperty(runDirKey, tempDir.resolve("partial-rpc-error-codex-runs").toString());
        System.clearProperty(modeKey);
        System.setProperty(partialKey, "20");
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            WorkerExecutionResult result = executor.executeOneRound(runtimeContext("codex"), "codex");

            assertEquals("partial_timeout", result.executionStatus());
            assertEquals(ExecutionOutcome.COMPLETED_PARTIAL, result.outcome());
            assertTrue(result.outputText().contains("codex partial answer before transport failure"));
            assertEquals(true, result.metadata().get("partial_output"));
            assertEquals("partial_timeout", result.metadata().get("provider_turn_status"));
            assertTrue(result.metadata().get("provider_error").toString().contains("502 Bad Gateway"));
            Path lastMessagePath = Path.of(result.metadata().get("provider_last_message_path").toString());
            assertTrue(Files.readString(lastMessagePath).contains("codex partial answer before transport failure"));
        } finally {
            restoreProperties(originals);
        }
    }

    @Test
    void codexRunFileMetadataIsAttachedToFailureResult() throws Exception {
        String runDirKey = "agentcloud.provider_runs.dir";
        String originalRunDir = System.getProperty(runDirKey);
        System.setProperty(runDirKey, tempDir.resolve("codex-runs").toString());
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

            Method buildPlan = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
                "buildPlan",
                LocalCliProviderConfig.ResolvedConfig.class,
                TaskRuntimeContext.class,
                String.class
            );
            buildPlan.setAccessible(true);
            Object plan = buildPlan.invoke(
                executor,
                new LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
                runtimeContext("codex"),
                "D:\\gitAll\\agent-cloud-harness"
            );
            Class<?> runFilesClass = Class.forName("com.agentcloud.worker.CodexAppServerWorkerExecutor$ProviderRunFiles");
            Method createRunFiles = runFilesClass.getDeclaredMethod(
                "create",
                String.class,
                String.class,
                String.class,
                plan.getClass()
            );
            createRunFiles.setAccessible(true);
            Object runFiles = createRunFiles.invoke(null, "codex", "task_codex_executor", "codex", plan);

            Method failureResult = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
                "failureResult",
                String.class,
                String.class,
                String.class,
                String.class,
                String.class,
                plan.getClass(),
                com.agentcloud.agent.AgentProviderStatus.class,
                long.class,
                Integer.class,
                String.class,
                runFilesClass
            );
            failureResult.setAccessible(true);
            WorkerExecutionResult result = (WorkerExecutionResult) failureResult.invoke(
                executor,
                "failed",
                "codex app-server test failure",
                "codex",
                "codex",
                "D:\\gitAll\\agent-cloud-harness",
                plan,
                null,
                12L,
                null,
                null,
                runFiles
            );

            Path promptPath = Path.of(result.metadata().get("provider_prompt_path").toString());
            Path metadataPath = Path.of(result.metadata().get("provider_run_metadata_path").toString());
            assertTrue(Files.exists(promptPath));
            assertTrue(Files.exists(metadataPath));
            assertTrue(Files.readString(promptPath).contains("Task Focus:"));
            assertTrue(Files.readString(metadataPath).contains("codex app-server test failure"));
        } finally {
            if (originalRunDir == null) {
                System.clearProperty(runDirKey);
            } else {
                System.setProperty(runDirKey, originalRunDir);
            }
        }
    }

    @Test
    void resumeThreadIdPrefersCodexSpecificMetadataBeforeGenericProviderSession() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(java.util.Map.of(
            "task_type", "coding",
            "intent", "Verify codex resume thread precedence.",
            "workspace", "D:\\gitAll\\agent-cloud-harness",
            "provider_session_id", "generic-provider-session",
            "provider_thread_id", "generic-provider-thread",
            "codex_thread_id", "codex-thread-specific"
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod("resumeThreadId", TaskRuntimeContext.class);
        method.setAccessible(true);

        assertEquals("codex-thread-specific", method.invoke(executor, context));
    }

    @Test
    void resumeThreadIdReturnsNullDuringRecoveryColdStartStages() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod("resumeThreadId", TaskRuntimeContext.class);
        method.setAccessible(true);

        TaskRuntimeContext sameWorkerRetry = runtimeContext("codex", new LinkedHashMap<>(java.util.Map.of(
            "task_type", "coding",
            "intent", "Verify codex recovery cold-start retry skips resume.",
            "workspace", "D:\\gitAll\\agent-cloud-harness",
            "recovery_stage", "same_worker_retry_scheduled",
            "provider_session_id", "generic-provider-session",
            "provider_thread_id", "generic-provider-thread",
            "codex_thread_id", "codex-thread-specific"
        )));
        TaskRuntimeContext autoHandoff = runtimeContext("codex", new LinkedHashMap<>(java.util.Map.of(
            "task_type", "coding",
            "intent", "Verify codex recovery handoff skips resume.",
            "workspace", "D:\\gitAll\\agent-cloud-harness",
            "recovery_stage", "auto_handoff_scheduled",
            "provider_session_id", "generic-provider-session",
            "provider_thread_id", "generic-provider-thread",
            "codex_thread_id", "codex-thread-specific"
        )));

        assertEquals(null, method.invoke(executor, sameWorkerRetry));
        assertEquals(null, method.invoke(executor, autoHandoff));
    }

    @Test
    void legacyTurnAbortedWithOutputPreservesAbortReasonAsPartialTimeout() throws Exception {
        Class<?> sessionClass = Class.forName("com.agentcloud.worker.CodexAppServerWorkerExecutor$JsonRpcSession");
        Constructor<?> constructor = sessionClass.getDeclaredConstructor(
            java.io.Writer.class,
            BufferedReader.class,
            java.io.OutputStream.class
        );
        constructor.setAccessible(true);
        String output = "x".repeat(240);
        StringReader input = new StringReader(
            "{\"jsonrpc\":\"2.0\",\"method\":\"codex/event\",\"params\":{\"msg\":{\"type\":\"agent_message\",\"message\":\"" + output + "\"}}}\n"
                + "{\"jsonrpc\":\"2.0\",\"method\":\"codex/event\",\"params\":{\"msg\":{\"type\":\"turn_aborted\",\"reason\":\"user_interrupted\"}}}\n"
        );
        Object session = constructor.newInstance(
            new StringWriter(),
            new BufferedReader(input),
            new ByteArrayOutputStream()
        );

        Method nextEnvelope = sessionClass.getDeclaredMethod("nextEnvelope", long.class);
        Method handleEnvelope = sessionClass.getDeclaredMethod("handleEnvelope", com.fasterxml.jackson.databind.JsonNode.class);
        Method toOutput = sessionClass.getDeclaredMethod("toOutput", String.class, String.class);
        nextEnvelope.setAccessible(true);
        handleEnvelope.setAccessible(true);
        toOutput.setAccessible(true);

        Object first = nextEnvelope.invoke(session, System.currentTimeMillis() + 1_000L);
        handleEnvelope.invoke(session, first);
        Object second = nextEnvelope.invoke(session, System.currentTimeMillis() + 1_000L);
        handleEnvelope.invoke(session, second);
        Object result = toOutput.invoke(session, "thread_abort_1", null);

        Method status = result.getClass().getDeclaredMethod("status");
        Method turnStatus = result.getClass().getDeclaredMethod("turnStatus");
        Method abortReason = result.getClass().getDeclaredMethod("abortReason");
        status.setAccessible(true);
        turnStatus.setAccessible(true);
        abortReason.setAccessible(true);

        assertEquals("partial_timeout", status.invoke(result));
        assertEquals("partial_timeout", turnStatus.invoke(result));
        assertEquals("user_interrupted", abortReason.invoke(result));
    }

    @Test
    void maxDurationRemainsHardLimitEvenWhenActivityTimeoutIsLarger() throws Exception {
        Class<?> sessionClass = Class.forName("com.agentcloud.worker.CodexAppServerWorkerExecutor$JsonRpcSession");
        Constructor<?> constructor = sessionClass.getDeclaredConstructor(
            java.io.Writer.class,
            BufferedReader.class,
            java.io.OutputStream.class,
            int.class
        );
        constructor.setAccessible(true);
        String output = "partial output that is long enough";
        StringReader input = new StringReader(
            "{\"jsonrpc\":\"2.0\",\"method\":\"codex/event\",\"params\":{\"msg\":{\"type\":\"agent_message\",\"message\":\"" + output + "\"}}}\n"
        );
        Object session = constructor.newInstance(
            new StringWriter(),
            new BufferedReader(input),
            new ByteArrayOutputStream(),
            10
        );

        Method awaitTurnCompletion = sessionClass.getDeclaredMethod("awaitTurnCompletion", String.class, long.class, long.class, int.class);
        Method toOutput = sessionClass.getDeclaredMethod("toOutput", String.class, String.class);
        Method status = null;
        Method timeoutKind = null;
        awaitTurnCompletion.setAccessible(true);
        toOutput.setAccessible(true);

        long startedAtMs = System.currentTimeMillis();
        Object terminal = awaitTurnCompletion.invoke(session, "running", 30_000L, 25L, 10);
        long elapsedMs = System.currentTimeMillis() - startedAtMs;
        Object result = toOutput.invoke(session, "thread_hard_limit", terminal);
        status = result.getClass().getDeclaredMethod("status");
        timeoutKind = result.getClass().getDeclaredMethod("timeoutKind");
        status.setAccessible(true);
        timeoutKind.setAccessible(true);

        assertTrue(elapsedMs < 5_000L, "max duration should not wait for larger activity timeout");
        assertEquals("partial_timeout", status.invoke(result));
        assertEquals("max_duration", timeoutKind.invoke(result));
    }

    @Test
    void codexTimeoutPropertiesPreferDocumentedProviderKeys() throws Exception {
        String activityKey = "agentcloud.providers.codex.turn_activity_timeout_ms";
        String legacyActivityKey = "agentcloud.codex.turnActivityTimeoutMs";
        String maxKey = "agentcloud.providers.codex.turn_max_duration_ms";
        String legacyMaxKey = "agentcloud.codex.turnMaxDurationMs";
        String codingMaxKey = "agentcloud.providers.codex.coding_turn_max_duration_ms";
        String legacyCodingMaxKey = "agentcloud.codex.codingTurnMaxDurationMs";
        String partialKey = "agentcloud.providers.codex.partial_timeout_min_output_chars";
        String legacyPartialKey = "agentcloud.codex.partialTimeoutMinOutputChars";
        Map<String, String> originals = snapshotProperties(
            activityKey, legacyActivityKey, maxKey, legacyMaxKey, codingMaxKey, legacyCodingMaxKey, partialKey, legacyPartialKey
        );
        System.setProperty(activityKey, "345000");
        System.setProperty(legacyActivityKey, "111000");
        System.setProperty(maxKey, "1200000");
        System.setProperty(legacyMaxKey, "222000");
        System.setProperty(codingMaxKey, "1500000");
        System.setProperty(legacyCodingMaxKey, "333000");
        System.setProperty(partialKey, "321");
        System.setProperty(legacyPartialKey, "123");
        try {
            AgentProviderRegistry registry = new AgentProviderRegistry();
            BuiltinAgentProviders.defaults().forEach(registry::register);
            CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
            Object plan = buildPlan(executor, runtimeContext("codex"), "D:\\gitAll\\agent-cloud-harness");

            Method activity = CodexAppServerWorkerExecutor.class.getDeclaredMethod("turnActivityTimeoutMs");
            Method max = CodexAppServerWorkerExecutor.class.getDeclaredMethod("turnMaxDurationMs", plan.getClass());
            Method partial = CodexAppServerWorkerExecutor.class.getDeclaredMethod("partialTimeoutOutputThreshold");
            activity.setAccessible(true);
            max.setAccessible(true);
            partial.setAccessible(true);

            assertEquals(345_000L, activity.invoke(executor));
            assertEquals(1_500_000L, max.invoke(executor, plan));
            assertEquals(321, partial.invoke(executor));
        } finally {
            restoreProperties(originals);
        }
    }

    @Test
    void systemPromptDefaultsToThinControlPlaneAutonomyContract() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod("systemPrompt", TaskRuntimeContext.class);
        method.setAccessible(true);
        String systemPrompt = (String) method.invoke(executor, runtimeContext("codex"));

        assertTrue(systemPrompt.contains("thin control plane"));
        assertTrue(systemPrompt.contains("broad autonomy"));
    }

    @Test
    void promptBuilderIncludesWorkspaceReferencesAndChecks() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "documentation",
            "intent", "补全文档并摸清 iOS 与鸿蒙维护流程。",
            "workspace", "D:\\gitAll\\MetaClip_iOS",
            "workspace_paths", List.of(
                "D:\\gitAll\\MetaClip_iOS",
                "D:\\gitAll\\MetaClip_Harmony"
            ),
            "reference_docs", List.of(
                "D:\\BaiduSyncdisk\\Obsidian Vault\\当前项目\\04_学习沉淀\\2026_app_ios_鸿蒙_扩展技术方向与概念清单.md"
            ),
            "deliverables", List.of(
                "docs/ARCHITECTURE.md",
                "docs/SPEC.md"
            ),
            "required_checks", List.of(
                "确认编译环境",
                "确认发布上架步骤",
                "确认调试排查方式"
            )
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildPlan",
            com.agentcloud.agent.providers.LocalCliProviderConfig.ResolvedConfig.class,
            TaskRuntimeContext.class,
            String.class
        );
        method.setAccessible(true);
        Object plan = method.invoke(
            executor,
            new com.agentcloud.agent.providers.LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
            context,
            "D:\\gitAll\\MetaClip_iOS"
        );
        Method promptGetter = plan.getClass().getDeclaredMethod("prompt");
        promptGetter.setAccessible(true);
        String prompt = (String) promptGetter.invoke(plan);

        assertTrue(prompt.contains("Workspaces:"));
        assertTrue(prompt.contains("D:\\gitAll\\MetaClip_iOS"));
        assertTrue(prompt.contains("Reference Inputs:"));
        assertTrue(prompt.contains("Expected Deliverables:"));
        assertTrue(prompt.contains("docs/SPEC.md"));
        assertTrue(prompt.contains("Required Checks:"));
        assertTrue(prompt.contains("确认发布上架步骤"));
    }

    @Test
    void promptBuilderIncludesWorkspaceRootsAsWorkspaceReferences() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "coding",
            "intent", "检查本地仓库并补测试。",
            "workspace_roots", List.of("D:\\gitAll\\articleeditor")
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildPlan",
            LocalCliProviderConfig.ResolvedConfig.class,
            TaskRuntimeContext.class,
            String.class
        );
        method.setAccessible(true);
        Object plan = method.invoke(
            executor,
            new LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
            context,
            "D:\\gitAll\\articleeditor"
        );
        Method promptGetter = plan.getClass().getDeclaredMethod("prompt");
        promptGetter.setAccessible(true);
        String prompt = (String) promptGetter.invoke(plan);

        assertTrue(prompt.contains("Workspaces:"));
        assertTrue(prompt.contains("D:\\gitAll\\articleeditor"));
    }

    @Test
    void codexResolvesWorkingDirectoryFromSingleWorkspaceRootsWhenExplicitCwdMissing() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "coding",
            "intent", "按 workspace_roots 执行本地代码任务。",
            "workspace_roots", List.of("D:\\gitAll\\articleeditor")
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "resolveWorkingDirectory",
            TaskRuntimeContext.class,
            com.agentcloud.model.Worker.class
        );
        method.setAccessible(true);

        assertEquals("D:\\gitAll\\articleeditor", method.invoke(executor, context, null));
    }

    @Test
    void codexDoesNotCollapseMultipleWorkspaceRootsIntoArbitraryCwd() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "coding",
            "intent", "多仓库任务应由 ChatFacade 拆成子任务。",
            "workspace_roots", List.of("D:\\gitAll\\articleeditor", "D:\\gitAll\\agent-cloud-harness")
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "resolveWorkingDirectory",
            TaskRuntimeContext.class,
            com.agentcloud.model.Worker.class
        );
        method.setAccessible(true);

        assertEquals(Path.of(System.getProperty("user.dir", ".")).toAbsolutePath().normalize().toString(),
            method.invoke(executor, context, null));
    }

    @Test
    void codexDoesNotInferCwdFromAliasSubstringInTaskText() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        Map<String, String> aliases = Map.of(
            "articleeditor", tempDir.resolve("articleeditor").toString());
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null, aliases);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "research",
            "intent", "分析 articleeditor 的撤回日志"
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "resolveWorkingDirectory",
            TaskRuntimeContext.class,
            com.agentcloud.model.Worker.class
        );
        method.setAccessible(true);

        String resolved = (String) method.invoke(executor, context, null);
        assertEquals(tempDir.toAbsolutePath().normalize().toString(), resolved);
    }

    @Test
    void codexFallsBackToNeutralWorkspaceWhenNoExplicitCwdAndAliasesConfigured() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        Map<String, String> aliases = Map.of(
            "articleeditor", tempDir.resolve("articleeditor").toString(),
            "agent-cloud-harness", tempDir.resolve("agent-cloud-harness").toString());
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null, aliases);
        TaskRuntimeContext context = runtimeContext("codex", new LinkedHashMap<>(Map.of(
            "task_type", "general",
            "intent", "general research task with no repo reference"
        )));

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "resolveWorkingDirectory",
            TaskRuntimeContext.class,
            com.agentcloud.model.Worker.class
        );
        method.setAccessible(true);

        String resolved = (String) method.invoke(executor, context, null);
        assertEquals(tempDir.toAbsolutePath().normalize().toString(), resolved);
    }

    @Test
    void codexWorkspaceGuidanceTellsAgentToCdIntoTarget() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        Map<String, String> aliases = Map.of(
            "articleeditor", "D:\\gitAll\\articleeditor");
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null, aliases);

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildWorkspaceGuidance", String.class);
        method.setAccessible(true);
        String guidance = (String) method.invoke(executor, "D:\\gitAll");

        assertTrue(guidance.contains("Available Workspaces:"));
        assertTrue(guidance.contains("articleeditor -> D:\\gitAll\\articleeditor"));
        assertTrue(guidance.contains("cd into that directory"));
        assertTrue(guidance.contains("neutral start"));
    }

    @Test
    void codexPlanUsesResolvedWindowsLaunchWrapperMetadata() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        Path cmdShim = Files.writeString(tempDir.resolve("codex.cmd"), "@echo off\r\necho codex\r\n");

        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildPlan",
            LocalCliProviderConfig.ResolvedConfig.class,
            TaskRuntimeContext.class,
            String.class
        );
        method.setAccessible(true);

        Object plan = method.invoke(
            executor,
            new LocalCliProviderConfig("codex", cmdShim.toString(), "X", "Y").resolve(),
            runtimeContext("codex"),
            "D:\\gitAll\\agent-cloud-harness"
        );

        Method commandGetter = plan.getClass().getDeclaredMethod("command");
        Method configuredBinaryGetter = plan.getClass().getDeclaredMethod("configuredBinary");
        Method executableTargetGetter = plan.getClass().getDeclaredMethod("executableTarget");
        Method launchModeGetter = plan.getClass().getDeclaredMethod("launchMode");
        commandGetter.setAccessible(true);
        configuredBinaryGetter.setAccessible(true);
        executableTargetGetter.setAccessible(true);
        launchModeGetter.setAccessible(true);

        @SuppressWarnings("unchecked")
        List<String> command = (List<String>) commandGetter.invoke(plan);
        assertEquals(List.of("cmd.exe", "/c", cmdShim.toString(), "app-server", "--listen", "stdio://"), command);
        assertEquals(cmdShim.toString(), configuredBinaryGetter.invoke(plan));
        assertEquals(cmdShim.toString(), executableTargetGetter.invoke(plan));
        assertEquals("cmd_file", launchModeGetter.invoke(plan));
    }

    @Test
    void codexBuildPlanIncludesWorkerProfileArgsAndMetadata() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        WorkerRegistry workerRegistry = new WorkerRegistry(registry);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, workerRegistry);
        TaskRuntimeContext context = runtimeContext("codex-openai", new LinkedHashMap<>(Map.of(
            "task_type", "coding",
            "intent", "Verify worker profile propagation into codex app-server plan.",
            "workspace", "D:\\gitAll\\agent-cloud-harness"
        )));

        Object plan = buildPlan(executor, context, "D:\\gitAll\\agent-cloud-harness");
        Method commandGetter = plan.getClass().getDeclaredMethod("command");
        Method providerProfileIdGetter = plan.getClass().getDeclaredMethod("providerProfileId");
        Method modelProviderGetter = plan.getClass().getDeclaredMethod("modelProvider");
        Method modelGetter = plan.getClass().getDeclaredMethod("model");
        Method cliProfileGetter = plan.getClass().getDeclaredMethod("cliProfile");
        commandGetter.setAccessible(true);
        providerProfileIdGetter.setAccessible(true);
        modelProviderGetter.setAccessible(true);
        modelGetter.setAccessible(true);
        cliProfileGetter.setAccessible(true);

        @SuppressWarnings("unchecked")
        List<String> command = (List<String>) commandGetter.invoke(plan);
        assertEquals("codex_openai_strong", providerProfileIdGetter.invoke(plan));
        assertEquals("OpenAI", modelProviderGetter.invoke(plan));
        assertEquals("gpt-5.4", modelGetter.invoke(plan));
        assertEquals("", cliProfileGetter.invoke(plan));
        assertTrue(command.contains("-c"));
        assertTrue(command.contains("model_provider=OpenAI"));
        // app-server 子命令不支持 -m；model 必须以 -c model="..." 形式下发，
        // 否则 codex-cli 0.169.0 直接 "unexpected argument '-m'" 退出。
        assertEquals(false, command.contains("-m"));
        assertTrue(command.contains("model=\"gpt-5.4\""));
    }

    @Test
    void execJsonCommandCarriesTaskProfileArgsAndConfigOverrides() throws Exception {
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        WorkerRegistry workerRegistry = new WorkerRegistry(registry);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, workerRegistry);
        LinkedHashMap<String, Object> metadata = new LinkedHashMap<>();
        metadata.put("task_type", "coding");
        metadata.put("intent", "Verify task profile propagation into codex exec_json command.");
        metadata.put("workspace", "D:\\gitAll\\agent-cloud-harness");
        metadata.put("preferred_provider_profile", "codex_task_override");
        metadata.put("provider_model_provider", "xfyun");
        metadata.put("provider_model", "xopglm51");
        metadata.put("provider_cli_profile", "monthly");
        TaskRuntimeContext context = runtimeContext("codex", metadata);

        Method buildExecJsonPlan = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildExecJsonPlan",
            LocalCliProviderConfig.ResolvedConfig.class,
            TaskRuntimeContext.class,
            String.class
        );
        buildExecJsonPlan.setAccessible(true);
        Object plan = buildExecJsonPlan.invoke(
            executor,
            new LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
            context,
            "D:\\gitAll\\agent-cloud-harness"
        );

        Class<?> runFilesClass = Class.forName("com.agentcloud.worker.CodexAppServerWorkerExecutor$ProviderRunFiles");
        Method createRunFiles = runFilesClass.getDeclaredMethod(
            "create",
            String.class,
            String.class,
            String.class,
            plan.getClass()
        );
        createRunFiles.setAccessible(true);
        Object runFiles = createRunFiles.invoke(null, "codex", "task_codex_executor", "codex", plan);

        Method execJsonCommand = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "execJsonCommand",
            LocalCliProviderConfig.ResolvedConfig.class,
            runFilesClass,
            plan.getClass()
        );
        execJsonCommand.setAccessible(true);

        @SuppressWarnings("unchecked")
        List<String> command = (List<String>) execJsonCommand.invoke(
            executor,
            new LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
            runFiles,
            plan
        );

        Method closeQuietly = runFilesClass.getDeclaredMethod("closeQuietly");
        closeQuietly.setAccessible(true);
        closeQuietly.invoke(runFiles);

        assertTrue(command.contains("exec"));
        assertTrue(command.contains("--json"));
        assertTrue(command.contains("-c"));
        assertTrue(command.contains("model_provider=xfyun"));
        assertTrue(command.contains("-m"));
        assertTrue(command.contains("xopglm51"));
        assertTrue(command.contains("-p"));
        assertTrue(command.contains("monthly"));
    }

    @Test
    void appServerPlanTranslatesProfileIntoConfigOverridesNotUnsupportedFlags() throws Exception {
        // codex-cli 0.169.0 的 `codex app-server` 不接受 -m/-p；旧实现把 profile 参数直接拼在
        // `app-server --listen stdio://` 后面，进程以 "unexpected argument '-m'" 秒退，
        // harness 侧只能看到 90s 后 initialize 超时（harness5.db codex-openai 两轮）。
        AgentProviderRegistry registry = new AgentProviderRegistry();
        BuiltinAgentProviders.defaults().forEach(registry::register);
        CodexAppServerWorkerExecutor executor = new CodexAppServerWorkerExecutor(registry, null);
        LinkedHashMap<String, Object> metadata = new LinkedHashMap<>();
        metadata.put("task_type", "coding");
        metadata.put("workspace", "D:\\gitAll\\agent-cloud-harness");
        metadata.put("provider_model_provider", "OpenAI");
        metadata.put("provider_model", "gpt-5.4");
        metadata.put("provider_cli_profile", "premium");

        Object plan = buildPlan(executor, runtimeContext("codex-openai", metadata), "D:\\gitAll\\agent-cloud-harness");
        Method commandMethod = plan.getClass().getDeclaredMethod("command");
        commandMethod.setAccessible(true);
        @SuppressWarnings("unchecked")
        List<String> command = (List<String>) commandMethod.invoke(plan);

        assertEquals(false, command.contains("-m"));
        assertEquals(false, command.contains("-p"));
        assertTrue(command.contains("model_provider=OpenAI"));
        assertTrue(command.contains("model=\"gpt-5.4\""));
        assertTrue(command.contains("profile=\"premium\""));
        assertEquals("app-server", command.get(command.indexOf("--listen") - 1));
    }

    private TaskRuntimeContext runtimeContext(String workerId) {
        LinkedHashMap<String, Object> metadata = new LinkedHashMap<>();
        metadata.put("task_type", "coding");
        metadata.put("intent", "Verify codex app-server execution routing.");
        metadata.put("workspace", "D:\\gitAll\\agent-cloud-harness");
        return runtimeContext(workerId, metadata);
    }

    private TaskRuntimeContext runtimeContext(String workerId, LinkedHashMap<String, Object> metadata) {
        Task task = new Task(
            "task_codex_executor",
            "session_codex_executor",
            null,
            "codex app-server",
            "active",
            "high",
            Instant.parse("2026-05-07T02:00:00Z"),
            Instant.parse("2026-05-07T02:00:00Z"),
            null,
            null,
            null,
            "summary",
            "exercise codex app-server executor",
            "run a single round",
            workerId,
            "continue",
            null,
            metadata
        );
        ActiveContext activeContext = new ActiveContext(
            "codex app-server context",
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            List.of(),
            "",
            "Task Focus: codex app-server",
            12
        );
        return new TaskRuntimeContext(task, null, null, List.of(), List.of(), List.of(), List.of(), activeContext, null);
    }

    private Object buildPlan(CodexAppServerWorkerExecutor executor, TaskRuntimeContext context, String cwd) throws Exception {
        Method method = CodexAppServerWorkerExecutor.class.getDeclaredMethod(
            "buildPlan",
            LocalCliProviderConfig.ResolvedConfig.class,
            TaskRuntimeContext.class,
            String.class
        );
        method.setAccessible(true);
        return method.invoke(
            executor,
            new LocalCliProviderConfig("codex", "codex", "X", "Y").resolve(),
            context,
            cwd
        );
    }

    private Map<String, String> snapshotProperties(String... keys) {
        LinkedHashMap<String, String> values = new LinkedHashMap<>();
        for (String key : keys) {
            values.put(key, System.getProperty(key));
        }
        return values;
    }

    private void restoreProperties(Map<String, String> values) {
        values.forEach((key, value) -> {
            if (value == null) {
                System.clearProperty(key);
            } else {
                System.setProperty(key, value);
            }
        });
    }

    private Path fakeCodexExecJsonCli() throws Exception {
        String body = """
            @echo off
            set OUT=
            :loop
            if "%1"=="" goto done
            if "%1"=="-o" (
              set OUT=%2
              shift
              shift
              goto loop
            )
            shift
            goto loop
            :done
            echo {"type":"session.created","session_id":"session_exec_json_test"}
            echo {"type":"message","text":"fallback output"}
            echo codex exec json result> "%OUT%"
            exit /b 0
            """;
        return Files.writeString(tempDir.resolve("codex-exec-json.cmd"), body);
    }

    private Path fakeFailingCodexExecJsonCli() throws Exception {
        String body = """
            @echo off
            set OUT=
            :loop
            if "%1"=="" goto done
            if "%1"=="-o" (
              set OUT=%2
              shift
              shift
              goto loop
            )
            shift
            goto loop
            :done
            echo {"type":"error","message":"codex exec json failed"}
            if not "%OUT%"=="" echo.> "%OUT%"
            exit /b 7
            """;
        return Files.writeString(tempDir.resolve("codex-exec-json-fail.cmd"), body);
    }

    private Path fakeStickyCodexAppServerCli() throws Exception {
        String body = """
            @echo off
            setlocal EnableExtensions
            set /p LINE=
            echo {"jsonrpc":"2.0","id":1,"result":{}}
            set /p LINE=
            set /p LINE=
            echo {"jsonrpc":"2.0","id":2,"result":{"threadId":"thread_sticky_app_server"}}
            set /p LINE=
            echo {"jsonrpc":"2.0","id":3,"result":{"status":"running"}}
            echo {"jsonrpc":"2.0","method":"item/completed","params":{"item":{"type":"agentMessage","text":"sticky app-server result","phase":"final_answer"}}}
            echo {"jsonrpc":"2.0","method":"turn/completed","params":{"turn":{"status":"completed"}}}
            ping -n 8 127.0.0.1 > nul
            exit /b 0
            """;
        return Files.writeString(tempDir.resolve("codex-sticky-app-server.cmd"), body);
    }

    private Path fakeTokenUsageCodexAppServerCli() throws Exception {
        // 形状取自 codex app-server 自带协议 schema（ThreadTokenUsageUpdatedNotification）：
        // params.tokenUsage.total.{totalTokens,inputTokens,cachedInputTokens,outputTokens,reasoningOutputTokens}
        String body = """
            @echo off
            setlocal EnableExtensions
            set /p LINE=
            echo {"jsonrpc":"2.0","id":1,"result":{}}
            set /p LINE=
            set /p LINE=
            echo {"jsonrpc":"2.0","id":2,"result":{"threadId":"thread_token_usage"}}
            set /p LINE=
            echo {"jsonrpc":"2.0","id":3,"result":{"status":"running"}}
            echo {"jsonrpc":"2.0","method":"thread/tokenUsage/updated","params":{"threadId":"thread_token_usage","turnId":"turn_token_usage","tokenUsage":{"last":{"totalTokens":234,"inputTokens":200,"cachedInputTokens":0,"outputTokens":34,"reasoningOutputTokens":34},"total":{"totalTokens":1234,"inputTokens":1000,"cachedInputTokens":200,"outputTokens":234,"reasoningOutputTokens":34},"modelContextWindow":272000}}}
            echo {"jsonrpc":"2.0","method":"item/completed","params":{"item":{"type":"agentMessage","text":"token usage ledger result","phase":"final_answer"}}}
            echo {"jsonrpc":"2.0","method":"turn/completed","params":{"turn":{"status":"completed"}}}
            ping -n 8 127.0.0.1 > nul
            exit /b 0
            """;
        return Files.writeString(tempDir.resolve("codex-token-usage-app-server.cmd"), body);
    }

    private Path fakePartialThenRpcErrorCodexAppServerCli() throws Exception {
        String body = """
            @echo off
            setlocal EnableExtensions
            set /p LINE=
            echo {"jsonrpc":"2.0","id":1,"result":{}}
            set /p LINE=
            set /p LINE=
            echo {"jsonrpc":"2.0","id":2,"result":{"threadId":"thread_partial_rpc_error"}}
            set /p LINE=
            echo {"jsonrpc":"2.0","id":3,"result":{"status":"running"}}
            echo {"jsonrpc":"2.0","method":"item/completed","params":{"item":{"type":"agentMessage","text":"codex partial answer before transport failure","phase":"final_answer"}}}
            echo {"jsonrpc":"2.0","id":4,"error":{"message":"502 Bad Gateway"}}
            exit /b 0
            """;
        return Files.writeString(tempDir.resolve("codex-partial-rpc-error.cmd"), body);
    }
}
