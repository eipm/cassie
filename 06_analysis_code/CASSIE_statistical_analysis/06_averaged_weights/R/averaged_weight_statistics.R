# CASSIE Three clinician averaged weight sensitivity and matched agreement.
# Status: Post hoc exploratory analysis.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "06_averaged_weights/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

d <- read.csv(file.path(data_dir, "LLM_100_scores_all_schemes.csv"))

ranked <- read.csv(file.path(data_dir, "LLM_20_case_ranked_scores.csv"))

matched <- read.csv(file.path(data_dir, "matched_10_composites_all_schemes.csv"))

conditions <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", 
    "Advanced System Prompt + RAG")

schemes <- c("original_RJ", "average_normalized", "average_raw")

for (spec in list(c("original_exact_tie_analysis.R", "exact_sr"), c("original_agreement_functions.R", 
    "iccA1"))) {
    loaded <- FALSE
    for (e in parse(file.path(module_root, "..", "04_score_sensitivity", "R", if (spec[1] == "original_exact_tie_analysis.R") 
        "03_exact_tie_contrasts.R"
    else "01_packet_agreement.R"))) if (is.call(e) && as.character(e[[1]])[1] == "<-" && is.symbol(e[[2]]) && 
        as.character(e[[2]]) == spec[2]) {
        eval(e)
        loaded <- TRUE
    }
    stopifnot(loaded)
}

permutations <- function(v) {
    if (length(v) == 1) 
        return(matrix(v, nrow = 1))
    do.call(rbind, lapply(seq_along(v), function(i) cbind(v[i], permutations(v[-i]))))
}

friedman_vectorized <- function(m, B = 100000L, seed = 20261126L) {
    n <- nrow(m)
    k <- ncol(m)
    r <- t(apply(m, 1, rank, ties.method = "average"))
    tie <- sum(apply(m, 1, function(x) sum(table(x)^3 - table(x))))
    corr <- 1 - tie/(n * (k^3 - k))
    obs <- as.numeric(friedman.test(m)$statistic)
    pp <- permutations(seq_len(k))
    s <- matrix(0, B, k)
    set.seed(seed)
    for (i in seq_len(n)) {
        pm <- matrix(r[i, ][as.vector(pp)], nrow = nrow(pp), ncol = k)
        s <- s + pm[sample.int(nrow(pp), B, replace = TRUE), , drop = FALSE]
    }
    q <- (12/(n * k * (k + 1)) * rowSums(s^2) - 3 * n * (k + 1))/corr
    list(statistic = obs, permutation_p = (sum(q >= obs - 1e-10) + 1)/(B + 1), B = B, seed = seed, Kendall_W = obs/(n * 
        (k - 1)), df = k - 1, mc_standard_error = sqrt(mean(q >= obs - 1e-10) * (1 - mean(q >= obs - 
        1e-10))/B))
}

set.seed(4628459L)

idx <- matrix(sample.int(20, 20 * 50000, replace = TRUE), nrow = 20)

omni <- list()

contrasts <- list()

rank_contrasts <- list()

firstplace <- list()

oi <- ci <- ri <- fi <- 0

for (si in seq_along(schemes)) {
    scheme <- schemes[si]
    z <- d[d$weight_scheme == scheme, ]
    m <- sapply(conditions, function(c) z[z$condition == c, ][order(z[z$condition == c, "vignette"]), 
        "exact_units"])
    den <- unique(z$units_denominator)
    stopifnot(length(den) == 1, nrow(m) == 20)
    for (type in c("five_configurations", "three_advanced")) {
        mm <- if (type == "five_configurations") 
            m
        else m[, 3:5, drop = FALSE]
        if (scheme == "original_RJ") {
            if (type == "five_configurations") {
                orig <- read.csv(file.path(data_dir, "inputs/original_omnibus.csv"))
                res <- list(statistic = orig$statistic, permutation_p = orig$permutation_p_value, B = orig$permutation_resamples, 
                  seed = orig$permutation_seed, Kendall_W = orig$kendalls_w, df = 4, mc_standard_error = sqrt(orig$permutation_p_value * 
                    (1 - orig$permutation_p_value)/1e+05))
            }
            else {
                orig <- read.csv(file.path(data_dir, "inputs/original_advanced_omnibus.csv"))[1, ]
                res <- list(statistic = orig$statistic, permutation_p = orig$permutation_p_value, B = orig$permutation_resamples, 
                  seed = 20260903, Kendall_W = orig$kendalls_w, df = 2, mc_standard_error = sqrt(orig$permutation_p_value * 
                    (1 - orig$permutation_p_value)/1e+05))
            }
            stopifnot(abs(res$statistic - as.numeric(friedman.test(mm)$statistic)) < 1e-10)
        }
        else res <- friedman_vectorized(mm, seed = 20261126L + ifelse(type == "three_advanced", 1L, 0L))
        oi <- oi + 1
        omni[[oi]] <- data.frame(weight_scheme = scheme, analysis = type, n_cases = 20, as.data.frame(res), 
            p_provenance = ifelse(scheme == "original_RJ", "Unchanged archived manuscript permutation p", 
                "New exploratory within-case label permutations"))
    }
    cc <- list()
    rr <- list()
    j <- 0
    rz <- ranked[ranked$weight_scheme == scheme, ]
    rm <- sapply(conditions, function(c) rz[rz$condition == c, ][order(rz[rz$condition == c, "vignette"]), 
        "rank_points"])
    for (a in 1:4) for (b in (a + 1):5) {
        j <- j + 1
        v <- m[, b] - m[, a]
        sr <- exact_sr(v)
        diff <- v * 100/den
        q <- quantile(colMeans(matrix(diff[idx], nrow = 20)), c(0.025, 0.975), type = 7)
        cc[[j]] <- data.frame(weight_scheme = scheme, first = conditions[a], second = conditions[b], 
            direction = paste(conditions[b], "minus", conditions[a]), advanced_vs_control = (a <= 2 && 
                b >= 3), mean_difference = mean(diff), paired_mean_ci_low = q[1], paired_mean_ci_high = q[2], 
            raw_p = sr["p"], rank_biserial = sr["r"], n_nonzero = sr["n_nonzero"], Wplus = sr["Wplus"], 
            bootstrap_B = 50000, bootstrap_seed = 4628459)
        delta <- 2 * (rm[, b] - rm[, a])
        sr2 <- exact_sr(delta)
        rr[[j]] <- data.frame(weight_scheme = scheme, first = conditions[a], second = conditions[b], 
            advanced_vs_control = (a <= 2 && b >= 3), mean_rank_point_difference = mean(delta)/2, raw_p = sr2["p"], 
            rank_biserial = sr2["r"], n_nonzero = sr2["n_nonzero"])
    }
    cc <- do.call(rbind, cc)
    cc$holm_all10 <- p.adjust(cc$raw_p, "holm")
    cc$holm_advanced_control6 <- NA
    cc$holm_advanced_control6[cc$advanced_vs_control] <- p.adjust(cc$raw_p[cc$advanced_vs_control], "holm")
    ci <- ci + 1
    contrasts[[ci]] <- cc
    rr <- do.call(rbind, rr)
    rr$holm_all10 <- p.adjust(rr$raw_p, "holm")
    rr$holm_advanced_control6 <- NA
    rr$holm_advanced_control6[rr$advanced_vs_control] <- p.adjust(rr$raw_p[rr$advanced_vs_control], "holm")
    ri <- ri + 1
    rank_contrasts[[ri]] <- rr
    sm <- read.csv(file.path(data_dir, "LLM_20_case_summary.csv"))
    counts <- sapply(conditions, function(c) sm$sole_first[sm$weight_scheme == scheme & sm$condition == 
        c])
    stopifnot(sum(counts) == 20)
    grid <- as.matrix(expand.grid(rep(list(0:20), 4)))
    grid <- cbind(grid, 20 - rowSums(grid))
    grid <- grid[grid[, 5] >= 0, , drop = FALSE]
    obs <- sum((counts - 4)^2/4)
    stats <- rowSums((grid - 4)^2/4)
    lp <- lgamma(21) - rowSums(lgamma(grid + 1)) + 20 * log(0.2)
    fi <- fi + 1
    firstplace[[fi]] <- data.frame(weight_scheme = scheme, n_cases = 20, counts = paste(counts, collapse = ";"), 
        pearson_chi_square = obs, exact_multinomial_p = sum(exp(lp[stats >= obs - 1e-12])))
}

write.csv(do.call(rbind, omni), file.path(out, "composite_omnibus_tests.csv"), row.names = FALSE)

allc <- do.call(rbind, contrasts)

write.csv(allc, file.path(out, "composite_all10_contrasts.csv"), row.names = FALSE)

write.csv(allc[allc$advanced_vs_control, ], file.path(out, "composite_six_contrasts.csv"), row.names = FALSE)

write.csv(do.call(rbind, rank_contrasts), file.path(out, "rank_point_contrasts.csv"), row.names = FALSE)

write.csv(do.call(rbind, firstplace), file.path(out, "first_place_inference.csv"), row.names = FALSE)

reference <- read.csv(file.path(data_dir, "inputs/reference_corrected_contrasts.csv"))

ref <- reference[reference$weight_scheme == "original", ]

base <- allc[allc$weight_scheme == "original_RJ", ]

stopifnot(identical(ref$direction, base$direction), max(abs(ref$raw_p - base$raw_p)) < 1e-14, max(abs(ref$rank_biserial - 
    base$rank_biserial)) < 1e-12, max(abs(ref$holm_primary6[ref$advanced_vs_control] - base$holm_advanced_control6[base$advanced_vs_control])) < 
    1e-14)

agreement <- list()

ai <- 0

for (scheme in schemes) for (pair in list(c("Rater_A", "LLM_judge"), c("Rater_B", "LLM_judge"), 
    c("Rater_A", "Rater_B"))) {
    a <- matched[matched$weight_scheme == scheme & matched$rater == pair[1], ]
    b <- matched[matched$weight_scheme == scheme & matched$rater == pair[2], ]
    a <- a[order(a$packet_code), ]
    b <- b[order(b$packet_code), ]
    stopifnot(identical(a$packet_code, b$packet_code))
    x <- a$score_100
    y <- b$score_100
    est <- iccA1(cbind(x, y))
    ai <- ai + 1
    agreement[[ai]] <- data.frame(weight_scheme = scheme, comparison = paste(pair, collapse = "_vs_"), 
        n_transcripts = 10, n_case_clusters = 2, first_mean = mean(x), reference_mean = mean(y), bias = mean(x - 
            y), mean_absolute_difference = mean(abs(x - y)), as.list(est))
}

write.csv(do.call(rbind, agreement), file.path(out, "matched_agreement_common_weights.csv"), row.names = FALSE)

print(do.call(rbind, omni), row.names = FALSE)

print(allc[allc$advanced_vs_control, c("weight_scheme", "direction", "mean_difference", "raw_p", "holm_advanced_control6")], 
    row.names = FALSE)

print(do.call(rbind, agreement)[, 1:10], row.names = FALSE)

writeLines(c("Original archived omnibus statistics and tie-corrected exact contrasts reproduced.", "All new clinical comparisons use the same 20 paired case blocks.", 
    "Holm corrections are separate six-comparison and ten-comparison families within each weight scheme; no adjustment across selection of weight schemes.", 
    "Averaged-weight analyses are post hoc exploratory sensitivity analyses, not a replacement primary endpoint.", 
    "Matched agreement still comprises two clinicians and two case clusters; RJ contributed weights only."), 
    file.path(out, "statistical_verification.txt"))
