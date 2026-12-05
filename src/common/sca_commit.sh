################################################################################
# the release version this sca was built from (git describe of the nearest v*
# tag, e.g. v0.2.0 or v0.2.0-10-g54f5df8), the git commit and that commit's
# date, so a copy of sca, such as the one in an sca image, can be told apart
# from the tree it came from. the version and the commit have a -dirty suffix
# when the tree had uncommitted changes. all are 'unknown' when sca was built
# outside a git checkout, and the version also when no v* tag was in reach.
# 'sca version' prints them.
#
# the values are SCA_VERSION, SCA_COMMIT and SCA_COMMIT_DATE in the Makefile,
# substituted at build time.
sca_version="@@@SCA VERSION@@@"
sca_commit="@@@SCA COMMIT@@@"
sca_commit_date="@@@SCA COMMIT DATE@@@"
