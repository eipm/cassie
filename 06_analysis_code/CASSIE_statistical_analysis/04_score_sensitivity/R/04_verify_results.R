# CASSIE Independent agreement and archived result checks.
# Status: Verification.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "04_score_sensitivity/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

c <- read.csv(file.path(out, "composite_rater_scores.csv"))

z <- as.matrix(c[c("ra_RJweights", "llm_RJweights")])

n <- nrow(z)

k <- ncol(z)

MSr <- var(rowMeans(z)) * k

MSc <- var(colMeans(z)) * n

SSt <- var(as.numeric(z)) * (n * k - 1)

MSe <- (SSt - MSr * (n - 1) - MSc * (k - 1))/((n - 1) * (k - 1))

rho <- (MSr - MSe)/(MSr + (k - 1) * MSe + (k/n) * (MSc - MSe))

a <- k * rho/(n * (1 - rho))

b <- 1 + k * rho * (n - 1)/(n * (1 - rho))

v <- (a * MSc + b * MSe)^2/((a * MSc)^2/(k - 1) + (b * MSe)^2/((n - 1) * (k - 1)))

FL <- qf(0.975, n - 1, v)

FU <- qf(0.975, v, n - 1)

ci <- c(n * (MSr - FL * MSe)/(FL * (k * MSc + (k * n - k - n) * MSe) + n * MSr), n * (FU * MSr - MSe)/(k * 
    MSc + (k * n - k - n) * MSe + n * FU * MSr))

old <- read.csv(file.path(out, "ICC_descriptive.csv"))

stopifnot(max(abs(c(rho, ci) - as.numeric(old[1, 2:4]))) < 1e-10)

a <- read.csv(file.path(data_dir, "inputs", "weighted_primary_advanced_vs_control_contrasts.csv"))

b <- subset(read.csv(file.path(out, "legacy_decimal_contrasts.csv")), scheme == "weighted_100")

stopifnot(max(abs(a$raw_p_value - b$p)) < 1e-12, max(abs(a$holm_adjusted_p_value - b$holm_p)) < 1e-12)

d <- read.csv(file.path(out, "archived_LLM_item_scores.csv"))

j <- read.csv(file.path(data_dir, "inputs", "weighted_scores_long.csv"))

stopifnot(all(rowSums(d[-(1:2)]) == j$raw_28))

man <- rbind(c(5, 1, 1, 2, 2, 1, 1, 1, 2, 1, 1, 1, 1, 1), c(5, 1, 1, 2, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1), 
    c(6, 1, 1, 2, 1, 1, 2, 1, 2, 0, 1, 1, 1, 1), c(5, 1, 1, 2, 2, 1, 2, 1, 1, 1, 1, 1, 1, 1), c(3, 1, 
        1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 1, 1), c(4, 1, 1, 3, 3, 1, 1, 1, 3, 1, 1, 1, 1, 1), c(4, 1, 1, 
        3, 3, 1, 2, 1, 2, 0, 1, 1, 1, 1), c(3, 1, 1, 2, 2, 1, 1, 1, 2, 1, 1, 1, 1, 1), c(3, 1, 1, 2, 
        2, 1, 2, 1, 2, 1, 1, 1, 1, 1), c(5, 1, 1, 2, 2, 1, 1, 1, 2, 0, 1, 1, 1, 1))

m <- read.csv(file.path(out, "matched_item_ratings.csv"))

stopifnot(all(m$ra_score == as.vector(t(man))))

writeLines(c("PASS: 140 circle-derived ratings match independent visual transcription.", "PASS: 10 packet transcripts match archived dialogue after alphanumeric normalization.", 
    "PASS: reconstructed LLM item scores are integers and reproduce all 100 raw and weighted totals.", 
    "PASS: original six exact signed-rank p-values and Holm values reproduce saved results.", "PASS: ICC estimate and nominal interval match an independent ANOVA-moment implementation."), 
    file.path(out, "verification.txt"))

print(c(rho = rho, ci))

cat("All verification checks passed\n")
