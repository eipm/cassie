# CASSIE Criterion analysis entry point.
# Status: Original analysis.

project_dir <- normalizePath(".", mustWork = TRUE)

source(file.path(project_dir, "R", "criterion_level_analysis.R"), chdir = FALSE)
