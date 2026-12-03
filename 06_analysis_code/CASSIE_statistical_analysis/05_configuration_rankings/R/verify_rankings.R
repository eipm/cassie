# CASSIE Independent check of clinician and LLM rank tables.
# Status: Verification.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "05_configuration_rankings/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

x <- read.csv(file.path(data_dir, "matched_ranked_scores.csv"))

for (panel in unique(x$panel)) {
    z <- x[x$panel == panel, ]
    for (v in unique(z$vignette)) {
        q <- z[z$vignette == v, ]
        r <- rank(-q$exact_units, ties.method = "average")
        stopifnot(identical(as.numeric(r), q$midrank), identical(as.numeric(6 - r), q$rank_points), sum(q$rank_points) == 
            15)
    }
}

s <- read.csv(file.path(data_dir, "matched_rank_summary.csv"))

f <- read.csv(file.path(data_dir, "matched_rank_frequencies.csv"))

for (panel in unique(x$panel)) {
    q <- x[x$panel == panel, ]
    ss <- s[s$panel == panel, ]
    for (i in seq_len(nrow(ss))) {
        v <- q[q$condition == ss$condition[i], ]
        stopifnot(sum(v$rank_points) == ss$total_rank_points[i], mean(v$midrank) == ss$mean_rank[i])
    }
    stopifnot(sum(ss$total_rank_points) == 30)
    for (rank in 1:5) stopifnot(sum(f$frequency[f$panel == panel & f$rank == rank]) == 2)
}

writeLines("Base R independently confirmed all 50 exact-unit within-case midranks and rank points, all 25 summaries, and all 25 rank-frequency column totals across five weighting/rater panels.", 
    file.path(out, "independent_R_verification.txt"))

cat("All rank checks passed.\n")
