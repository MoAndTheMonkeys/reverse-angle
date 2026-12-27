#include <stdint.h>
int32_t ra_fit(const double *rows, int32_t n, double *out);
void ra_gaze(const double *model, const double *features, double *xy);
double ra_sample_duration(double start, double next);
void ra_stats(const double *samples, int32_t n, double duration, double *out);
