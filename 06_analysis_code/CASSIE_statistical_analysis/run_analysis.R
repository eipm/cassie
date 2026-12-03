# CASSIE statistical analysis entry point.
# Modes: review (default), clinical, language, figures, all, or round2.
# For the revised clinical results and Figures 2 and S1, run:
# Rscript run_analysis.R round2 /path/to/judge_item_scores_100_transcripts_uniform_citation.csv [output_directory]
# The other modes reproduce the earlier archived analyses.

file_argument <- grep("^--file=", commandArgs(FALSE), value = TRUE)
package_root <- if (length(file_argument)) {
  dirname(normalizePath(gsub("~+~", " ", sub("^--file=", "", file_argument[1]), fixed = TRUE), mustWork = TRUE))
} else {
  normalizePath(".", mustWork = TRUE)
}
arguments <- commandArgs(trailingOnly = TRUE)
mode <- if (length(arguments)) arguments[1] else "review"
if (mode == "round2") {
  if (length(arguments) < 2L || length(arguments) > 3L || !file.exists(arguments[2])) {
    stop("Usage: Rscript run_analysis.R round2 <uniform-citation CSV> [output_directory]", call. = FALSE)
  }
  out <- if (length(arguments) == 3L) path.expand(arguments[3]) else file.path(package_root, "08_round_2", "results")
  source(file.path(package_root, "08_round_2", "R", "round_2_analysis.R"))
  run_round2(package_root, arguments[2], out)
  out <- normalizePath(out, mustWork = TRUE)
  figures <- file.path(out, "figures")
  figure_script <- file.path(package_root, "07_figures", "R", "reexport_figures.R")
  exit_status <- system2(file.path(R.home("bin"), "Rscript"), shQuote(c(figure_script, figures, out)))
  if (exit_status != 0L) stop("Round 2 figure export failed.")
  source(file.path(package_root, "07_figures", "R", "figure_s1.R"))
  export_figure_s1(file.path(package_root, "06_averaged_weights", "data", "averaged_weights.csv"), figures)
  message("Completed Round 2 analysis and figure export: ", out)
  quit(save = "no", status = 0L)
}
stopifnot(mode %in% c("review", "clinical", "language", "figures", "all"))
check_dir <- file.path(package_root, "checks")
dir.create(file.path(check_dir, "logs"), recursive = TRUE, showWarnings = FALSE)
status_rows <- list()

run_step <- function(module, script, label, pass_results = TRUE) {
  previous_directory <- getwd()
  on.exit(setwd(previous_directory))
  setwd(file.path(package_root, module))
  log_path <- file.path(check_dir, "logs", paste0(label, ".txt"))
  script_path <- file.path(package_root, module, script)
  child_arguments <- if (pass_results) {
    c(script_path, file.path(package_root, module, "results"))
  } else {
    script_path
  }
  message("Running ", label)
  exit_status <- system2(file.path(R.home("bin"), "Rscript"),
    args = shQuote(child_arguments), stdout = log_path, stderr = log_path)
  status_rows[[length(status_rows) + 1L]] <<- data.frame(
    analysis = label, exit_status = exit_status,
    passed = identical(exit_status, 0L), stringsAsFactors = FALSE)
  write.csv(do.call(rbind, status_rows), file.path(check_dir, paste0(mode, "_run_status.csv")), row.names = FALSE)
  if (exit_status != 0L) stop("Analysis stopped: ", label, ". See ", log_path)
}

if (mode %in% c("clinical", "all")) {
  run_step("01_clinical", "run_weighted_analysis.R", "weighted_clinical", FALSE)
  run_step("01_clinical", "run_criterion_level_analysis.R", "criterion_level", FALSE)
}
if (mode %in% c("language", "all")) {
  run_step("02_language", "R/readability_inference.R", "readability", FALSE)
  run_step("02_language", "R/integrated_nlp_inference.R", "integrated_language", FALSE)
}
if (mode %in% c("review", "all")) {
  run_step("04_score_sensitivity", "R/01_packet_agreement.R", "packet_agreement")
  run_step("04_score_sensitivity", "R/02_score_sensitivity.R", "score_sensitivity")
  run_step("04_score_sensitivity", "R/03_exact_tie_contrasts.R", "exact_tie_contrasts")
  run_step("04_score_sensitivity", "R/04_verify_results.R", "revision_verification")
  run_step("03_clinician_agreement", "R/clinician_specific_agreement.R", "clinician_agreement")
  run_step("05_configuration_rankings", "R/verify_rankings.R", "ranking_verification")
  run_step("06_averaged_weights", "R/averaged_weight_statistics.R", "averaged_weights")
}
if (mode %in% c("figures", "all")) {
  run_step("07_figures", "R/reexport_figures.R", "figures_300dpi")
  run_step("07_figures", "R/linguistic_figure.R", "earlier_language_figure", FALSE)
}
writeLines(capture.output(sessionInfo()), file.path(check_dir, paste0(mode, "_session_info.txt")))
message("Completed ", mode, " analysis.")
