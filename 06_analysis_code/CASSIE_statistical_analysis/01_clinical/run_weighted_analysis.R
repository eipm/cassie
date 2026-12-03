# CASSIE Original weighted clinical analysis entry point.
# Status: Original analysis.

args <- commandArgs(trailingOnly = FALSE)

file_arg <- grep("^--file=", args, value = TRUE)

project_dir <- if (length(file_arg)) {
    dirname(normalizePath(gsub("~+~", " ", sub("^--file=", "", file_arg[1]), fixed = TRUE), mustWork = TRUE))
} else {
    normalizePath(".", mustWork = TRUE)
}

setwd(project_dir)

source(file.path(project_dir, "R", "weighted_analysis.R"), local = globalenv())
