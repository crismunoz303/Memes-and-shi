#include "FenrirBridge.h"
#include "c-api.h"
#include <stdio.h>
#include <math.h>
#include <unistd.h>
#include <limits.h>

void *ms_fenrir_create(const char *root) {
    char model[PATH_MAX], voices[PATH_MAX], tokens[PATH_MAX], data[PATH_MAX], lexicon[PATH_MAX * 2];
    snprintf(model,sizeof model,"%s/model.onnx",root);
    snprintf(voices,sizeof voices,"%s/voices.bin",root);
    snprintf(tokens,sizeof tokens,"%s/tokens.txt",root);
    snprintf(data,sizeof data,"%s/espeak-ng-data",root);
    snprintf(lexicon,sizeof lexicon,"%s/lexicon-us-en.txt,%s/lexicon-zh.txt",root,root);
    if (access(model,R_OK)||access(voices,R_OK)||access(tokens,R_OK)||access(data,R_OK)) return NULL;
    SherpaOnnxOfflineTtsConfig cfg = {0};
    cfg.model.kokoro.model=model; cfg.model.kokoro.voices=voices;
    cfg.model.kokoro.tokens=tokens; cfg.model.kokoro.data_dir=data;
    cfg.model.kokoro.lexicon=lexicon; cfg.model.kokoro.length_scale=1.0f;
    cfg.model.num_threads=2; cfg.model.provider="cpu";
    cfg.max_num_sentences=1; cfg.silence_scale=0.2f;
    const SherpaOnnxOfflineTts *engine=SherpaOnnxCreateOfflineTts(&cfg);
    if (!engine) return NULL;
    if (SherpaOnnxOfflineTtsNumSpeakers(engine)!=1 || SherpaOnnxOfflineTtsSampleRate(engine)!=24000) {
        SherpaOnnxDestroyOfflineTts(engine); return NULL;
    }
    return (void *)engine;
}
int ms_fenrir_generate(void *engine, const char *text, const char *path) {
    if (!engine || !text || !*text) return 0;
    const SherpaOnnxGeneratedAudio *a=SherpaOnnxOfflineTtsGenerate(engine,text,0,1.06f);
    if (!a) return 0;
    int ok=0;
    if (a->samples && a->n>2400 && a->sample_rate==24000) {
        double power=0; int clipped=0;
        for (int i=0;i<a->n;i++) { if (!isfinite(a->samples[i])) goto done; power+=a->samples[i]*a->samples[i]; if (fabsf(a->samples[i])>=.999f) clipped++; }
        if (power/a->n>0.000001 && power/a->n<0.25 && (double)clipped/a->n<0.005) ok=SherpaOnnxWriteWave(a->samples,a->n,a->sample_rate,path);
    }
    done: SherpaOnnxDestroyOfflineTtsGeneratedAudio(a);
    return ok;
}
void ms_fenrir_destroy(void *engine) { if (engine) SherpaOnnxDestroyOfflineTts(engine); }
