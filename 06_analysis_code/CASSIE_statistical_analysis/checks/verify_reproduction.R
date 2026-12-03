# Verify that reorganized analysis scripts reproduce frozen numerical results.

file_argument <- grep("^--file=", commandArgs(FALSE), value = TRUE)
this_file <- gsub("~+~", " ", sub("^--file=", "", file_argument[1]), fixed = TRUE)
root <- dirname(dirname(normalizePath(this_file, mustWork = TRUE)))
modules <- c(clinician_agreement = "03_clinician_agreement/results",
             score_sensitivity = "04_score_sensitivity/results",
             averaged_weights = "06_averaged_weights/results",
             clinical = "01_clinical/outputs/weighted_analysis",
             language = "02_language/results")
rows <- list()
for (name in names(modules)) {
  reference_dir <- file.path(root, "reference_results", name)
  if (!dir.exists(reference_dir)) next
  reference_files <- list.files(reference_dir, pattern = "[.]csv$", full.names = TRUE, recursive = TRUE)
  for (reference_file in reference_files) {
    relative_file <- substring(reference_file, nchar(reference_dir) + 2L)
    candidate <- file.path(root, modules[[name]], relative_file)
    if (!file.exists(candidate)) next
    expected <- read.csv(reference_file, check.names = FALSE, stringsAsFactors = FALSE)
    actual <- read.csv(candidate, check.names = FALSE, stringsAsFactors = FALSE)
    comparison <- all.equal(expected, actual, tolerance = 1e-10, check.attributes = FALSE)
    rows[[length(rows) + 1L]] <- data.frame(
      analysis = name, file = relative_file, rows = nrow(actual),
      passed = isTRUE(comparison),
      detail = if (isTRUE(comparison)) "Matched reference" else paste(comparison, collapse = "; "),
      stringsAsFactors = FALSE)
  }
}
results <- do.call(rbind, rows)
stopifnot(!is.null(results), all(c("clinician_agreement", "score_sensitivity", "averaged_weights") %in% results$analysis))
write.csv(results, file.path(root, "checks", "numerical_reproduction.csv"), row.names = FALSE)
if (!all(results$passed)) stop("Some numerical results differed; see checks/numerical_reproduction.csv")
cat(nrow(results), "numerical tables matched their frozen references.\n")
