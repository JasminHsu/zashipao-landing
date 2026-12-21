SET local check_function_bodies = off;

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON SEQUENCES FROM "anon";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON SEQUENCES FROM "authenticated";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON SEQUENCES FROM "service_role";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON FUNCTIONS FROM "anon";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON FUNCTIONS FROM "authenticated";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON FUNCTIONS FROM "service_role";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON TABLES FROM "anon";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON TABLES FROM "authenticated";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" REVOKE ALL ON TABLES FROM "service_role";

REVOKE ALL ON FUNCTION "public"."book_session"(uuid, bigint[]) FROM "anon";

REVOKE ALL ON FUNCTION "public"."book_session"(uuid, bigint[]) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."cancel_booking"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."cancel_booking"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."claim_hosting_email"(jsonb) FROM "anon";

REVOKE ALL ON FUNCTION "public"."claim_hosting_email"(jsonb) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."create_recurring_goal"(text, text, integer, integer, date, date, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."create_recurring_goal"(text, text, integer, integer, date, date, text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."delete_recurring_goal"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."delete_recurring_goal"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."detach_skipped_task"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."detach_skipped_task"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."detach_skipped_task"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."ensure_recurring_tasks"(date) FROM "anon";

REVOKE ALL ON FUNCTION "public"."ensure_recurring_tasks"(date) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."ensure_weekly_tasks"(date) FROM "anon";

REVOKE ALL ON FUNCTION "public"."ensure_weekly_tasks"(date) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) FROM "anon";

REVOKE ALL ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."finish_my_session"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."finish_my_session"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."get_hosting_status"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."get_hosting_status"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."get_session_result"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."get_session_result"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."get_session_room"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."get_session_room"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"(uuid) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."get_waiting_session"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."get_waiting_session"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."leave_room_presence"(uuid, uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."leave_room_presence"(uuid, uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."list_available_sessions"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."list_guided_sessions"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) FROM "anon";

REVOKE ALL ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) FROM "anon";

REVOKE ALL ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) FROM "anon";

REVOKE ALL ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."my_session_counts"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."my_session_counts"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."my_session_display_name"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."my_session_display_name"(uuid) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."my_session_display_name"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) FROM "anon";

REVOKE ALL ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."recurring_period_for"(text, integer, date, date) FROM "anon";

REVOKE ALL ON FUNCTION "public"."recurring_period_for"(text, integer, date, date) FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."recurring_period_for"(text, integer, date, date) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."rls_auto_enable"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."rls_auto_enable"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."rls_auto_enable"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."room_chat"(uuid, uuid, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."room_chat"(uuid, uuid, text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."room_presence_heartbeat"(uuid, uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."room_presence_heartbeat"(uuid, uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."session_reflection"(uuid, text, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."session_reflection"(uuid, text, text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."session_review_tasks"(uuid, bigint) FROM "anon";

REVOKE ALL ON FUNCTION "public"."session_review_tasks"(uuid, bigint) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."set_room_task_completed"(uuid, bigint, boolean) FROM "anon";

REVOKE ALL ON FUNCTION "public"."set_room_task_completed"(uuid, bigint, boolean) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."set_task_completion"(bigint, boolean) FROM "anon";

REVOKE ALL ON FUNCTION "public"."set_task_completion"(bigint, boolean) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."set_task_completions"(bigint[], boolean) FROM "anon";

REVOKE ALL ON FUNCTION "public"."set_task_completions"(bigint[], boolean) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."stop_recurring_goal"(uuid) FROM "anon";

REVOKE ALL ON FUNCTION "public"."stop_recurring_goal"(uuid) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."sync_task_completed_at"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."sync_task_completed_at"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."sync_task_completed_at"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."sync_weekly_goal_to_recurring"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."sync_weekly_goal_to_recurring"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."sync_weekly_goal_to_recurring"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."track_booking_result"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."track_booking_result"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."track_booking_result"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."track_recurring_skip"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."track_recurring_skip"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."track_recurring_skip"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."track_result_assignment"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."track_result_assignment"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."track_result_assignment"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."track_result_schedule"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."track_result_schedule"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."track_result_schedule"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."track_result_task"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."track_result_task"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."track_result_task"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."update_booking_tasks"(uuid, bigint[]) FROM "anon";

REVOKE ALL ON FUNCTION "public"."update_booking_tasks"(uuid, bigint[]) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."update_recurring_goal"(uuid, text, text, integer, integer, date, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."update_recurring_goal"(uuid, text, text, integer, integer, date, text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."update_recurring_goal_v2"(uuid, text, text, integer, integer, date, date, text) FROM "anon";

REVOKE ALL ON FUNCTION "public"."update_recurring_goal_v2"(uuid, text, text, integer, integer, date, date, text) FROM "service_role";

REVOKE ALL ON FUNCTION "public"."validate_recurring_goal"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."validate_recurring_goal"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."validate_recurring_goal"() FROM "service_role";

REVOKE ALL ON FUNCTION "public"."validate_user_time_zone"() FROM "anon";

REVOKE ALL ON FUNCTION "public"."validate_user_time_zone"() FROM "authenticated";

REVOKE ALL ON FUNCTION "public"."validate_user_time_zone"() FROM "service_role";

REVOKE ALL ON SEQUENCE "public"."weekly_task_ids" FROM "anon";

REVOKE ALL ON SEQUENCE "public"."weekly_task_ids" FROM "authenticated";

REVOKE ALL ON SEQUENCE "public"."weekly_task_ids" FROM "service_role";

REVOKE ALL ON TABLE "public"."attendance_events" FROM "anon";

REVOKE ALL ON TABLE "public"."attendance_events" FROM "authenticated";

REVOKE ALL ON TABLE "public"."attendance_release_gate" FROM "anon";

REVOKE ALL ON TABLE "public"."attendance_release_gate" FROM "authenticated";

REVOKE ALL ON TABLE "public"."attendance_release_gate" FROM "service_role";

REVOKE ALL ON TABLE "public"."booking_events" FROM "anon";

REVOKE ALL ON TABLE "public"."booking_events" FROM "authenticated";

REVOKE ALL ON TABLE "public"."booking_tasks" FROM "anon";

REVOKE ALL ON TABLE "public"."bookings" FROM "anon";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "anon";

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "anon";

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "authenticated";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "anon";

REVOKE ALL ON TABLE "public"."recurring_goals" FROM "anon";

REVOKE ALL ON TABLE "public"."room_messages" FROM "anon";

REVOKE ALL ON TABLE "public"."room_messages" FROM "authenticated";

REVOKE ALL ON TABLE "public"."room_presence" FROM "anon";

REVOKE ALL ON TABLE "public"."room_presence" FROM "authenticated";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "anon";

REVOKE ALL ON TABLE "public"."session_reflections" FROM "anon";

REVOKE ALL ON TABLE "public"."session_reflections" FROM "authenticated";

REVOKE ALL ON TABLE "public"."session_result_tasks" FROM "anon";

REVOKE ALL ON TABLE "public"."session_results" FROM "anon";

REVOKE ALL ON TABLE "public"."tasks" FROM "anon";

REVOKE ALL ON TABLE "public"."user_preferences" FROM "anon";

REVOKE ALL ON TABLE "public"."weekly_goals" FROM "anon";

REVOKE ALL ON TABLE "public"."attendance_events" FROM "service_role";

GRANT MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE "public"."attendance_events" TO "service_role";

REVOKE ALL ON TABLE "public"."booking_events" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."booking_events" TO "service_role";

REVOKE ALL ON TABLE "public"."booking_tasks" FROM "authenticated";

GRANT SELECT ON TABLE "public"."booking_tasks" TO "authenticated";

REVOKE ALL ON TABLE "public"."booking_tasks" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."booking_tasks" TO "service_role";

REVOKE ALL ON TABLE "public"."bookings" FROM "authenticated";

GRANT SELECT ON TABLE "public"."bookings" TO "authenticated";

REVOKE ALL ON TABLE "public"."bookings" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."bookings" TO "service_role";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "authenticated";

GRANT SELECT ON TABLE "public"."hosting_eligibility" TO "authenticated";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."hosting_eligibility" TO "service_role";

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."hosting_notification_outbox" TO "service_role";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "authenticated";

GRANT SELECT ON TABLE "public"."reconciled_attendance" TO "authenticated";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."reconciled_attendance" TO "service_role";

REVOKE ALL ON TABLE "public"."recurring_goals" FROM "authenticated";

GRANT INSERT, SELECT, UPDATE ON TABLE "public"."recurring_goals" TO "authenticated";

REVOKE ALL ON TABLE "public"."recurring_goals" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."recurring_goals" TO "service_role";

REVOKE ALL ON TABLE "public"."room_messages" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."room_messages" TO "service_role";

REVOKE ALL ON TABLE "public"."room_presence" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."room_presence" TO "service_role";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "authenticated";

GRANT SELECT ON TABLE "public"."session_attendance" TO "authenticated";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_attendance" TO "service_role";

REVOKE ALL ON TABLE "public"."session_reflections" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_reflections" TO "service_role";

REVOKE ALL ON TABLE "public"."session_result_tasks" FROM "authenticated";

GRANT SELECT ON TABLE "public"."session_result_tasks" TO "authenticated";

REVOKE ALL ON TABLE "public"."session_result_tasks" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_result_tasks" TO "service_role";

REVOKE ALL ON TABLE "public"."session_results" FROM "authenticated";

GRANT SELECT ON TABLE "public"."session_results" TO "authenticated";

REVOKE ALL ON TABLE "public"."session_results" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_results" TO "service_role";

REVOKE ALL ON TABLE "public"."sessions" FROM "anon";

GRANT SELECT ON TABLE "public"."sessions" TO "anon";

REVOKE ALL ON TABLE "public"."sessions" FROM "authenticated";

GRANT SELECT ON TABLE "public"."sessions" TO "authenticated";

REVOKE ALL ON TABLE "public"."sessions" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."sessions" TO "service_role";

REVOKE ALL ON TABLE "public"."tasks" FROM "authenticated";

GRANT DELETE, INSERT, SELECT, UPDATE ON TABLE "public"."tasks" TO "authenticated";

REVOKE ALL ON TABLE "public"."tasks" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."tasks" TO "service_role";

REVOKE ALL ON TABLE "public"."user_preferences" FROM "authenticated";

GRANT INSERT, SELECT, UPDATE ON TABLE "public"."user_preferences" TO "authenticated";

REVOKE ALL ON TABLE "public"."user_preferences" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."user_preferences" TO "service_role";

REVOKE ALL ON TABLE "public"."weekly_goals" FROM "authenticated";

GRANT INSERT, SELECT, UPDATE ON TABLE "public"."weekly_goals" TO "authenticated";

REVOKE ALL ON TABLE "public"."weekly_goals" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."weekly_goals" TO "service_role";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO "anon";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO "authenticated";

ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO "service_role";
