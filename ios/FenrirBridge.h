#ifndef FENRIR_BRIDGE_H
#define FENRIR_BRIDGE_H
void *ms_fenrir_create(const char *root);
int ms_fenrir_generate(void *engine, const char *text, const char *path);
void ms_fenrir_destroy(void *engine);
#endif
