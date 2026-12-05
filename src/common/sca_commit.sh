################################################################################
# the git commit this sca was built from and that commit's date, so a copy of
# sca, such as the one in an sca image, can be told apart from the tree it came
# from. the commit has a -dirty suffix when the tree had uncommitted changes.
# both are 'unknown' when sca was built outside a git checkout.
#
# the values are SCA_COMMIT and SCA_COMMIT_DATE in the Makefile, substituted at
# build time.
sca_commit="@@@SCA COMMIT@@@"
sca_commit_date="@@@SCA COMMIT DATE@@@"
