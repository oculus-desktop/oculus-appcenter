// GLib's integer comparison for sizes and other 64-bit values, which the vapi only has for int
[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);
