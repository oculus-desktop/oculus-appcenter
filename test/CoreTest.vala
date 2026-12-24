void main (string[] args) {
    Test.init (ref args);
    add_card_tests ();
    add_compatibility_tests ();
    add_download_plan_tests ();
    add_houston_tests ();
    add_mise_tests ();
    add_stripe_tests ();
    Test.run ();
}
