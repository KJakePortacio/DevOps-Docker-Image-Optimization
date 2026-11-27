import time
t0 = time.perf_counter()

import torch
from transformers import AutoTokenizer, AutoModelForSequenceClassification
t_import = time.perf_counter()

MODEL = "distilbert/distilbert-base-uncased-finetuned-sst-2-english"
tok = AutoTokenizer.from_pretrained(MODEL)
model = AutoModelForSequenceClassification.from_pretrained(MODEL)
model.eval()
t_load = time.perf_counter()

def predict(text):
    inputs = tok(text, return_tensors="pt")
    with torch.no_grad():
        logits = model(**inputs).logits
    return model.config.id2label[logits.argmax(-1).item()]

r1 = predict("I love learning!")
t_first = time.perf_counter()
r2 = predict("I hate learning!")
t_second = time.perf_counter()

print(r1, r2)
print(f"import libs:    {t_import - t0:.2f}s")
print(f"load model:     {t_load - t_import:.2f}s")
print(f"first predict:  {t_first - t_load:.2f}s")
print(f"second predict: {t_second - t_first:.2f}s")
