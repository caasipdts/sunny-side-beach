"""Recompute stored visit type after chronological sync imports."""


def migrate(cr, version):
    cr.execute("""
        UPDATE sunnyside_visit AS visit
           SET visitor_type = CASE
               WHEN visit.visitor_id IS NULL THEN 'new'
               WHEN EXISTS (
                   SELECT 1
                     FROM sunnyside_visit AS prior
                    WHERE prior.visitor_id = visit.visitor_id
                      AND prior.state = 'checked_in'
                      AND (
                          prior.check_in_datetime < visit.check_in_datetime
                          OR (
                              prior.check_in_datetime = visit.check_in_datetime
                              AND prior.id < visit.id
                          )
                      )
               ) THEN 'returning'
               ELSE 'new'
           END
    """)
