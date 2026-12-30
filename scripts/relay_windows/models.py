"""The two checkpoints are cached at setup time. Inference stays offline."""

from huggingface_hub import snapshot_download

SPEECH = ("openai/whisper-large-v3-turbo", "41f01f3fe87f28c78e2fbf8b568835947dd65ed9")
ANSWER = ("Qwen/Qwen3-4B-Instruct-2507", "cdbee75f17c01a7cc42f958dc650907174af0554")


def checkpoint(spec, *, download=False):
    name, revision = spec
    return snapshot_download(
        name, revision=revision, local_files_only=not download,
        allow_patterns=["*.safetensors", "*.json", "merges.txt", "LICENSE"],
    )


class LocalModels:
    def __init__(self):
        import torch
        from transformers import (AutoModelForCausalLM, AutoTokenizer, WhisperProcessor,
                                  WhisperForConditionalGeneration)

        self.torch = torch
        self.device = "cuda" if torch.cuda.is_available() else "cpu"
        self.dtype = torch.float16 if self.device == "cuda" else torch.float32
        options = dict(local_files_only=True, torch_dtype=self.dtype, device_map=self.device)
        speech = checkpoint(SPEECH)
        answer = checkpoint(ANSWER)
        self.processor = WhisperProcessor.from_pretrained(speech, local_files_only=True)
        self.whisper = WhisperForConditionalGeneration.from_pretrained(speech, **options).eval()
        self.tokenizer = AutoTokenizer.from_pretrained(answer, local_files_only=True)
        self.llm = AutoModelForCausalLM.from_pretrained(answer, **options).eval()

    def transcribe(self, audio, language):
        with self.torch.inference_mode():
            features = self.processor(audio, sampling_rate=16_000, return_tensors="pt",
                                      return_attention_mask=True)
            tokens = self.whisper.generate(
                features.input_features.to(self.device, dtype=self.dtype),
                attention_mask=features.attention_mask.to(self.device),
                language=None if language == "auto" else language,
                task="transcribe", do_sample=False, num_beams=1,
                max_new_tokens=192, no_repeat_ngram_size=5,
            )
            return self.processor.batch_decode(tokens, skip_special_tokens=True)[0].strip()

    def generate(self, prompt, emit, cancelled):
        from transformers import StoppingCriteria, TextStreamer

        class Stream(TextStreamer):
            def on_finalized_text(self, text, stream_end=False):
                if text and not cancelled.is_set():
                    emit(text)

        class Cancel(StoppingCriteria):
            def __call__(self, *args, **kwargs):
                return cancelled.is_set()

        with self.torch.inference_mode():
            tokens = self.tokenizer.apply_chat_template(
                prompt, add_generation_prompt=True, return_tensors="pt", return_dict=True,
            ).to(self.device)
            self.llm.generate(
                **tokens, max_new_tokens=384, do_sample=False, temperature=None, top_p=None,
                top_k=None, repetition_penalty=1.06, stopping_criteria=[Cancel()],
                streamer=Stream(self.tokenizer, skip_prompt=True, skip_special_tokens=True),
            )


if __name__ == "__main__":
    for spec in (SPEECH, ANSWER):
        print(f"Preparing {spec[0]} ...", flush=True)
        checkpoint(spec, download=True)
