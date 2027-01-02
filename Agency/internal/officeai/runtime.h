#ifndef AGENCY_RUNTIME_H
#define AGENCY_RUNTIME_H
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
typedef struct office_engine office_engine;
typedef struct office_call office_call;
office_engine *office_model_open(const char *, const char *, int, int);
void office_model_close(office_engine *);
office_call *office_create(office_engine *);
void office_cancel(office_call *);
void office_destroy(office_call *);
int office_run(office_call *, const char *, const char *, int, const unsigned char *, size_t, uintptr_t);
int office_input(office_call *);
int office_count(office_call *);
int office_speak(office_call *,const char *,const char **,size_t *);
#endif
