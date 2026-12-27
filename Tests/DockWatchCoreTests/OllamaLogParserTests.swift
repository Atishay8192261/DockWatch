import DockWatchCore
import Foundation
import Testing

@Suite("OllamaLogParser Tests")
struct OllamaLogParserTests {
    @Test("Extracts TTFT prefill, decode tok/s, prefix cache hit, and GIN endpoint")
    func parsesLlamaServerAndGinMetrics() {
        let sampleLog = """
        llama_model_loader: - kv   0:                       general.architecture str              = gpt-oss
        print_info: model type            = 20B
        print_info: general.name          = n/a
        srv   find_better:    - prompt with length   14551, lcp =    2077, f_keep = 0.405, f_sim = 0.348
        slot   operator(): id  0 | task 18464 | new prompt, n_ctx_slot = 32768, n_keep = 4, task.n_tokens = 5962
        slot print_timing: id  0 | task 18464 | n_gen =    100, tg =  18.12 t/s, tg_3s =  18.30 t/s
        slot print_timing: id  0 | task 18464 | prompt eval time =     912.42 ms /   561 tokens (    1.63 ms per token,   614.85 tokens per second)
        slot print_timing: id  0 | task 18464 |        eval time =   47961.24 ms /   947 tokens (   50.70 ms per token,    19.72 tokens per second)
        slot print_timing: id  0 | task 18464 |       total time =   48873.67 ms /  1508 tokens
        [GIN] 2026/12/26 - 19:11:19 | 200 |   48.92s |       127.0.0.1 | POST     "/v1/responses"
        [GIN] 2026/12/26 - 19:24:04 | 200 | 491.292µs |       127.0.0.1 | GET      "/api/ps"
        """

        let runs = OllamaLogParser.parse(logText: sampleLog)
        #expect(runs.count == 1)

        let run = runs[0]
        #expect(run.modelName == "gpt-oss (20B)")
        #expect(run.endpoint == "/v1/responses")
        #expect(run.promptTokens == 561)
        #expect(run.generatedTokens == 947)
        #expect(abs(run.prefillMs - 912.42) < 0.01)
        #expect(abs(run.prefillTokensPerSec - 614.85) < 0.01)
        #expect(abs(run.decodeTokensPerSec - 19.72) < 0.01)
        #expect(abs((run.prefixCacheRatio ?? 0) - 0.405) < 0.001)
        #expect(run.contextSize == 32768)
        #expect(run.waitLabel == "Instant")
        #expect(run.speedLabel == "Smooth")
    }
}
