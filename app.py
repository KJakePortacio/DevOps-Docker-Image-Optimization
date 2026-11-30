import argparse
import os
import time

START = time.perf_counter()
MODEL_ID = os.getenv(
    "MODEL_ID", "distilbert/distilbert-base-uncased-finetuned-sst-2-english"
)
MODEL_REVISION = os.getenv(
    "MODEL_REVISION", "714eb0fa89d2f80546fda750413ed43d93601a13"
)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--ready-only",
        action="store_true",
        help="Load the model and exit; useful for measuring startup to readiness.",
    )
    args = parser.parse_args()

    import torch
    from transformers import AutoModelForSequenceClassification, AutoTokenizer

    imported = time.perf_counter()
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")

    tokenizer = AutoTokenizer.from_pretrained(
        MODEL_ID, revision=MODEL_REVISION
    )
    model = AutoModelForSequenceClassification.from_pretrained(
        MODEL_ID, revision=MODEL_REVISION
    )
    model.to(device)
    model.eval()
    if device.type == "cuda":
        torch.cuda.synchronize()

    ready = time.perf_counter()
    print(
        f"MODEL_READY device={device} startup_seconds={ready - START:.2f} "
        f"model_load_seconds={ready - imported:.2f}",
        flush=True,
    )
    if args.ready_only:
        return

    def predict(text):
        inputs = tokenizer(text, return_tensors="pt")
        inputs = {key: value.to(device) for key, value in inputs.items()}
        with torch.inference_mode():
            logits = model(**inputs).logits
        if device.type == "cuda":
            torch.cuda.synchronize()
        return model.config.id2label[logits.argmax(-1).item()]

    for sample in ("I love learning!", "I hate learning!"):
        print(f"{sample!r} -> {predict(sample)}")


if __name__ == "__main__":
    main()
