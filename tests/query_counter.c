/* Count real store calls in this test executable only, without runtime instrumentation. */
#include "valareborn.h"

static int queries;
int take_queries(void) {
    int total = queries;
    queries = 0;
    return total;
}

extern __typeof__(vala_reborn_database_query) __real_vala_reborn_database_query;
GPtrArray *__wrap_vala_reborn_database_query(ValaRebornDatabase *db, const gchar *sql,
                                             gchar **values, gint length, GError **error) {
    queries++;
    return __real_vala_reborn_database_query(db, sql, values, length, error);
}
