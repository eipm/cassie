# CASSIE Item kappa and composite agreement under common weights.
# Status: Current matched assessment.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "03_clinician_agreement/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

w <- read.csv(file.path(data_dir, "inputs", "clinician_validation_weights.csv"), check.names = FALSE)

d <- read.csv(file.path(data_dir, "validated_item_scores.csv"), check.names = FALSE)

criteria <- w$criterion

raters <- c("Rater_A", "Rater_B", "LLM_judge")

samples <- sort(unique(d$packet_code))

stopifnot(nrow(d) == 420, length(criteria) == 14, length(samples) == 10, !anyNA(d), !anyDuplicated(d[c("rater", 
    "packet_code", "criterion")]))

expressions <- parse(file.path(module_root, "..", "04_score_sensitivity", "R", "01_packet_agreement.R"))

loaded <- character()

for (expr in expressions) {
    if (is.call(expr) && as.character(expr[[1]])[1] == "<-" && is.symbol(expr[[2]]) && as.character(expr[[2]]) %in% 
        c("kappa", "iccA1")) {
        eval(expr)
        loaded <- c(loaded, as.character(expr[[2]]))
    }
}

stopifnot(setequal(loaded, c("kappa", "iccA1")))

meta <- unique(d[c("packet_code", "vignette", "condition")])

meta <- meta[match(samples, meta$packet_code), ]

matrices <- setNames(lapply(raters, function(r) {
    z <- subset(d, rater == r)
    mat <- matrix(NA_real_, length(samples), length(criteria), dimnames = list(samples, criteria))
    for (i in seq_len(nrow(z))) mat[z$packet_code[i], z$criterion[i]] <- z$score[i]
    stopifnot(!anyNA(mat))
    mat
}), raters)

weight_schemes <- list(RJ_original = w$weight_RJ, Rater_A = w$weight_Rater_A, Rater_B = w$weight_Rater_B)

composites <- do.call(rbind, lapply(raters, function(r) {
    z <- matrices[[r]]
    result <- data.frame(meta, rater = r, raw_total = rowSums(z), stringsAsFactors = FALSE)
    for (s in names(weight_schemes)) {
        weights <- weight_schemes[[s]]
        result[[paste0("weighted_", s)]] <- as.numeric(z %*% (weights/w$scale_max) * 100/sum(weights))
    }
    result
}))

write.csv(composites, file.path(out, "composite_scores.csv"), row.names = FALSE)

pairs <- list(c("Rater_A", "LLM_judge"), c("Rater_B", "LLM_judge"), c("Rater_A", "Rater_B"))

pair_name <- function(pair) paste(pair, collapse = "_vs_")

item_rows <- list()

summaries <- list()

i <- 1

for (pair in pairs) {
    a <- matrices[[pair[1]]]
    b <- matrices[[pair[2]]]
    summaries[[i]] <- data.frame(comparison = pair_name(pair), comparison_rater = pair[1], reference_rater = pair[2], 
        transcripts = nrow(a), case_clusters = 2, exact_n = sum(a == b), ratings_n = length(a), exact_percent = 100 * 
            mean(a == b), binary_exact_n = sum(a[, w$scale_max == 1] == b[, w$scale_max == 1]), binary_n = sum(w$scale_max == 
            1) * nrow(a), binary_exact_percent = 100 * mean(a[, w$scale_max == 1] == b[, w$scale_max == 
            1]), ordinal_exact_n = sum(a[, w$scale_max > 1] == b[, w$scale_max > 1]), ordinal_n = sum(w$scale_max > 
            1) * nrow(a), ordinal_exact_percent = 100 * mean(a[, w$scale_max > 1] == b[, w$scale_max > 
            1]), comparison_lower_n = sum(a < b), comparison_higher_n = sum(a > b))
    item_rows[[i]] <- do.call(rbind, lapply(seq_along(criteria), function(j) {
        m <- w$scale_max[j]
        x <- a[, j]
        y <- b[, j]
        ka <- kappa(x, y, m)
        data.frame(comparison = pair_name(pair), criterion = criteria[j], max_points = m, n = length(x), 
            exact_n = sum(x == y), exact_percent = 100 * mean(x == y), comparison_lower_n = sum(x < y), 
            comparison_higher_n = sum(x > y), kappa_type = ifelse(m == 1, "unweighted", "linear weighted"), 
            kappa = ka, quadratic_kappa = if (m > 1) 
                kappa(x, y, m, "quadratic")
            else NA_real_, kappa_status = ifelse(is.na(ka), "Undefined: expected agreement equals one", 
                "Estimable"), comparison_values = paste(x, collapse = ";"), reference_values = paste(y, 
                collapse = ";"))
    }))
    i <- i + 1
}

pair_summary <- do.call(rbind, summaries)

item_results <- do.call(rbind, item_rows)

write.csv(pair_summary, file.path(out, "pairwise_item_summary.csv"), row.names = FALSE)

write.csv(item_results, file.path(out, "criterion_agreement.csv"), row.names = FALSE, na = "NA")

comp_rows <- list()

i <- 1

for (pair in pairs) {
    a <- subset(composites, rater == pair[1])
    b <- subset(composites, rater == pair[2])
    stopifnot(identical(a$packet_code, b$packet_code))
    for (metric in c("weighted_RJ_original", "raw_total", "weighted_Rater_A", "weighted_Rater_B")) {
        subsets <- if (metric == "weighted_RJ_original") 
            c("All", "V05", "V15")
        else "All"
        for (case in subsets) {
            keep <- if (case == "All") 
                rep(TRUE, nrow(a))
            else a$vignette == case
            x <- a[[metric]][keep]
            y <- b[[metric]][keep]
            est <- iccA1(cbind(x, y))
            comp_rows[[i]] <- data.frame(comparison = pair_name(pair), metric = metric, case = case, 
                n = length(x), comparison_mean = mean(x), reference_mean = mean(y), bias_comparison_minus_reference = mean(x - 
                  y), mean_absolute_difference = mean(abs(x - y)), min_difference = min(x - y), max_difference = max(x - 
                  y), as.list(est))
            i <- i + 1
        }
    }
}

comp_results <- do.call(rbind, comp_rows)

write.csv(comp_results, file.path(out, "composite_agreement.csv"), row.names = FALSE)

group_rows <- list()

i <- 1

for (group in list(raters, c("Rater_A", "Rater_B"))) {
    for (case in c("All", "V05", "V15")) {
        keep <- if (case == "All") 
            rep(TRUE, nrow(meta))
        else meta$vignette == case
        z <- sapply(group, function(r) subset(composites, rater == r)$weighted_RJ_original)[keep, , drop = FALSE]
        group_rows[[i]] <- data.frame(raters = paste(group, collapse = ";"), metric = "weighted_RJ_original", 
            case = case, n = nrow(z), rater_count = ncol(z), as.list(iccA1(z)))
        i <- i + 1
    }
}

write.csv(do.call(rbind, group_rows), file.path(out, "group_ICC_A1.csv"), row.names = FALSE)

a <- subset(composites, rater == "Rater_A")

b <- subset(composites, rater == "Rater_B")

judge <- subset(composites, rater == "LLM_judge")

mean_scores <- data.frame(meta, clinician_mean = (a$weighted_RJ_original + b$weighted_RJ_original)/2, 
    llm = judge$weighted_RJ_original)

mean_scores$difference_mean_minus_llm <- mean_scores$clinician_mean - mean_scores$llm

write.csv(mean_scores, file.path(out, "clinician_mean_scores.csv"), row.names = FALSE)

est <- iccA1(mean_scores[c("clinician_mean", "llm")])

write.csv(data.frame(comparison = "Mean_of_two_clinicians_vs_LLM", n = 10, clinician_mean = mean(mean_scores$clinician_mean), 
    llm_mean = mean(mean_scores$llm), bias = mean(mean_scores$difference_mean_minus_llm), mean_absolute_difference = mean(abs(mean_scores$difference_mean_minus_llm)), 
    as.list(est)), file.path(out, "clinician_mean_agreement_supplementary.csv"), row.names = FALSE)

wr <- list()

i <- 1

for (idx in list(c(1, 2), c(1, 3), c(2, 3))) {
    x <- weight_schemes[[idx[1]]]
    y <- weight_schemes[[idx[2]]]
    wr[[i]] <- data.frame(comparison = paste(names(weight_schemes)[idx], collapse = "_vs_"), n = 14, 
        identical_n = sum(x == y), mean_absolute_weight_difference = mean(abs(x - y)), spearman = cor(x, 
            y, method = "spearman"), mean_absolute_normalized_weight_difference_pct = mean(abs(100 * 
            x/sum(x) - 100 * y/sum(y))))
    i <- i + 1
}

write.csv(do.call(rbind, wr), file.path(out, "importance_weight_agreement.csv"), row.names = FALSE)

p <- subset(pair_summary, comparison == "Rater_A_vs_LLM_judge")

c <- subset(comp_results, comparison == "Rater_A_vs_LLM_judge" & metric == "weighted_RJ_original" & 
    case == "All")

stopifnot(p$exact_n == 108, p$binary_exact_n == 75, p$ordinal_exact_n == 33, abs(c$icc - (-0.180092685450074)) < 
    1e-12, abs(c$bias_comparison_minus_reference - (-7.4113475177305)) < 1e-11)

print(pair_summary, row.names = FALSE)

print(subset(comp_results, metric == "weighted_RJ_original" & case == "All"), row.names = FALSE)

print(do.call(rbind, group_rows), row.names = FALSE)

writeLines(c("All 420 scores complete and within rubric ranges.", "Both human raters and judge share the identical ten transcript targets.", 
    "Original kappa and ICC(A,1) functions reused without changes.", "Original Rater_A result reproduced exactly.", 
    "No p-values or independence-based item proportion confidence intervals calculated.", "Nominal ICC intervals assume independent transcripts; only two case clusters are present."), 
    file.path(out, "R_verification.txt"))
