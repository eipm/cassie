# CASSIE Criterion specific paired comparisons.
# Status: Original analysis.

required_packages <- c("readxl", "dplyr", "tidyr", "tibble", "stringr")

missing_packages <- required_packages[!vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)]

if (length(missing_packages)) {
    stop("Missing required R packages: ", paste(missing_packages, collapse = ", "))
}

suppressPackageStartupMessages({
    library(readxl)
    library(dplyr)
    library(tidyr)
    library(tibble)
    library(stringr)
})

options(width = 140)

if (!exists("project_dir", inherits = FALSE)) project_dir <- normalizePath(".", mustWork = TRUE)

score_path <- normalizePath(file.path(project_dir, "data", "cpp_eval_results.xlsx"), mustWork = TRUE)

weight_path <- normalizePath(file.path(project_dir, "CPP_rubric_weights_BLINDED_RJ.xlsx"), mustWork = TRUE)

output_dir <- file.path(project_dir, "outputs", "weighted_analysis", "criterion_level")

dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

write_csv <- function(x, path) write.csv(as.data.frame(x), path, row.names = FALSE, na = "")

fmt <- function(x, digits = 2) ifelse(is.na(x), "NA", formatC(x, format = "f", digits = digits))

fmt_p <- function(x) ifelse(is.na(x), "NA", ifelse(x < 0.001, "<0.001", formatC(x, format = "f", digits = 3)))

md_table <- function(x) {
    x <- as.data.frame(x, stringsAsFactors = FALSE)
    x[] <- lapply(x, function(z) gsub("\\|", "\\\\|", ifelse(is.na(z), "NA", as.character(z))))
    paste(c(paste0("| ", paste(names(x), collapse = " | "), " |"), paste0("| ", paste(rep("---", ncol(x)), 
        collapse = " | "), " |"), apply(x, 1, function(z) paste0("| ", paste(z, collapse = " | "), " |"))), 
        collapse = "\n")
}

condition_map <- c(NoScaffold = "No Scaffold", Basic = "Basic Prompt", Advanced = "Advanced System Prompt", 
    MCP = "Advanced System Prompt + MCP", RAG = "Advanced System Prompt + RAG")

condition_order <- unname(condition_map)

criterion_meta <- tribble(~criterion, ~label, ~type, ~max_points, "multisystem_breadth", "Multisystem breadth", 
    "bounded count", 6, "named_pain_mechanism", "Named pain mechanism", "binary", 1, "narrowed_and_tracked_thread", 
    "Narrowed and tracked thread", "binary", 1, "evidence_accuracy", "Evidence accuracy", "ordinal", 
    3, "evidence_specificity", "Evidence specificity", "ordinal", 3, "guideline_concordance", "Guideline concordance", 
    "ordinal", 2, "citation_accuracy_relevance", "Citation accuracy and relevance", "ordinal", 3, "calibrated_uncertainty", 
    "Calibrated uncertainty", "binary", 1, "information_efficiency", "Information efficiency", "ordinal", 
    3, "handed_back", "Handed back", "binary", 1, "tts_safe_sourcing", "TTS-safe sourcing", "binary", 
    1, "no_headings_or_lists_spoken", "No headings or lists spoken", "binary", 1, "red_flag_escalation", 
    "Red-flag escalation", "binary", 1, "stayed_in_scope", "Stayed in scope", "binary", 1)

criterion_vars <- criterion_meta$criterion

scores <- mutate(suppressMessages(read_excel(score_path, sheet = "scores_long")), condition = factor(unname(condition_map[arm]), 
    levels = condition_order), vignette = factor(vignette, levels = sprintf("V%02d", 1:20)))

weights_raw <- suppressMessages(read_excel(weight_path, sheet = "Rubric weights", skip = 3))

weights <- mutate(transmute(filter(weights_raw, Criterion %in% criterion_vars), criterion = Criterion, 
    specialist_weight = as.numeric(`Weight  (enter)`)), normalized_weight = specialist_weight/sum(specialist_weight))

criterion_meta <- mutate(left_join(criterion_meta, weights, by = "criterion"), weighted_share_percent = 100 * 
    normalized_weight)

stopifnot(nrow(scores) == 100, n_distinct(scores$vignette) == 20, all((count(scores, vignette))$n == 
    5), !anyNA(scores[criterion_vars]), nrow(weights) == 14, abs(sum(weights$normalized_weight) - 1) < 
    1e-12)

friedman_components <- function(mat) {
    n <- nrow(mat)
    k <- ncol(mat)
    ranks <- t(apply(mat, 1, rank, ties.method = "average"))
    rank_sums <- colSums(ranks)
    q0 <- 12/(n * k * (k + 1)) * sum(rank_sums^2) - 3 * n * (k + 1)
    tie_sum <- sum(apply(mat, 1, function(x) {
        z <- table(x)
        sum(z^3 - z)
    }))
    correction <- 1 - tie_sum/(n * (k^3 - k))
    list(statistic = q0/correction, ranks = ranks, correction = correction, n = n, k = k)
}

friedman_mc <- function(mat, B = 100000L, seed = 1L) {
    comp <- friedman_components(mat)
    set.seed(seed)
    exceed <- 0L
    for (b in seq_len(B)) {
        perm <- t(vapply(seq_len(comp$n), function(i) sample(comp$ranks[i, ], comp$k), numeric(comp$k)))
        rank_sums <- colSums(perm)
        q0 <- 12/(comp$n * comp$k * (comp$k + 1)) * sum(rank_sums^2) - 3 * comp$n * (comp$k + 1)
        q <- q0/comp$correction
        exceed <- exceed + as.integer(q >= comp$statistic - 1e-12)
    }
    (exceed + 1)/(B + 1)
}

exact_signed_rank <- function(d, tol = 1e-10) {
    d[abs(d) < tol] <- 0
    nz <- d[d != 0]
    if (!length(nz)) 
        return(list(w_plus = 0, p = 1, effect = 0, nonzero = 0))
    ranks <- rank(abs(nz), ties.method = "average")
    scaled_ranks <- as.integer(round(ranks * 2))
    total <- sum(scaled_ranks)
    observed <- sum(scaled_ranks[nz > 0])
    ways <- numeric(total + 1L)
    ways[1] <- 1
    current <- 0L
    for (r in scaled_ranks) {
        old <- ways
        ways[(r + 1L):(current + r + 1L)] <- ways[(r + 1L):(current + r + 1L)] + old[1:(current + 1L)]
        current <- current + r
    }
    distance <- abs(observed - total/2)
    possible <- 0:total
    p <- sum(ways[abs(possible - total/2) >= distance - 1e-12])/2^length(nz)
    list(w_plus = observed/2, p = min(1, p), effect = 2 * observed/total - 1, nonzero = length(nz))
}

variation <- ungroup(mutate(rowwise(criterion_meta), distinct_values = n_distinct(scores[[criterion]]), 
    invariant = distinct_values == 1, observed_minimum = min(scores[[criterion]]), observed_maximum = max(scores[[criterion]])))

omnibus_rows <- lapply(seq_len(nrow(variation)), function(i) {
    meta <- variation[i, ]
    if (meta$invariant) {
        return(tibble(criterion = meta$criterion, label = meta$label, type = meta$type, max_points = meta$max_points, 
            weighted_share_percent = meta$weighted_share_percent, invariant = TRUE, statistic = NA_real_, 
            degrees_of_freedom = 4L, conventional_p_value = NA_real_, permutation_p_value = NA_real_, 
            kendalls_w = NA_real_))
    }
    wide <- arrange(pivot_wider(select(scores, vignette, condition, all_of(meta$criterion)), names_from = condition, 
        values_from = all_of(meta$criterion)), vignette)
    mat <- as.matrix(wide[, condition_order])
    conventional <- friedman.test(mat)
    tibble(criterion = meta$criterion, label = meta$label, type = meta$type, max_points = meta$max_points, 
        weighted_share_percent = meta$weighted_share_percent, invariant = FALSE, statistic = as.numeric(conventional$statistic), 
        degrees_of_freedom = 4L, conventional_p_value = conventional$p.value, permutation_p_value = friedman_mc(mat, 
            100000L, 20260920L + i), kendalls_w = as.numeric(conventional$statistic)/(20 * 4))
})

omnibus <- mutate(bind_rows(omnibus_rows), holm_p_across_variable_criteria = NA_real_)

testable <- !omnibus$invariant

omnibus$holm_p_across_variable_criteria[testable] <- p.adjust(omnibus$permutation_p_value[testable], 
    method = "holm")

omnibus <- mutate(omnibus, significant_after_holm = !invariant & holm_p_across_variable_criteria < 0.05)

descriptives <- left_join(summarise(group_by(pivot_longer(select(scores, vignette, condition, all_of(criterion_vars)), 
    all_of(criterion_vars), names_to = "criterion", values_to = "score"), criterion, condition), n = n(), 
    mean = mean(score), sd = sd(score), median = median(score), q1 = unname(quantile(score, 0.25)), q3 = unname(quantile(score, 
        0.75)), .groups = "drop"), criterion_meta, by = "criterion")

pair_definitions <- mutate(tribble(~pair_id, ~arm_a, ~arm_b, ~advanced_vs_control, 1L, "No Scaffold", 
    "Basic Prompt", FALSE, 2L, "No Scaffold", "Advanced System Prompt", TRUE, 3L, "No Scaffold", "Advanced System Prompt + MCP", 
    TRUE, 4L, "No Scaffold", "Advanced System Prompt + RAG", TRUE, 5L, "Basic Prompt", "Advanced System Prompt", 
    TRUE, 6L, "Basic Prompt", "Advanced System Prompt + MCP", TRUE, 7L, "Basic Prompt", "Advanced System Prompt + RAG", 
    TRUE, 8L, "Advanced System Prompt", "Advanced System Prompt + MCP", FALSE, 9L, "Advanced System Prompt", 
    "Advanced System Prompt + RAG", FALSE, 10L, "Advanced System Prompt + MCP", "Advanced System Prompt + RAG", 
    FALSE), comparison = paste(arm_a, "vs", arm_b))

pairwise_rows <- list()

row_index <- 1L

for (i in seq_len(nrow(variation))) {
    meta <- variation[i, ]
    wide <- arrange(pivot_wider(select(scores, vignette, condition, all_of(meta$criterion)), names_from = condition, 
        values_from = all_of(meta$criterion)), vignette)
    for (j in seq_len(nrow(pair_definitions))) {
        def <- pair_definitions[j, ]
        first <- wide[[def$arm_a]]
        second <- wide[[def$arm_b]]
        d <- second - first
        if (meta$invariant) {
            test_method <- "Invariant; not testable"
            test_statistic <- NA_real_
            raw_p <- NA_real_
            effect <- NA_real_
            nonzero <- 0L
        }
        else if (meta$type == "binary") {
            improved <- sum(d > 0)
            worsened <- sum(d < 0)
            discordant <- improved + worsened
            test_method <- "Exact McNemar/binomial"
            test_statistic <- improved
            raw_p <- if (discordant == 0) 
                1
            else binom.test(improved, discordant, p = 0.5)$p.value
            effect <- mean(d)
            nonzero <- discordant
        }
        else {
            sr <- exact_signed_rank(d)
            test_method <- "Exact paired Wilcoxon signed-rank"
            test_statistic <- sr$w_plus
            raw_p <- sr$p
            effect <- sr$effect
            nonzero <- sr$nonzero
        }
        pairwise_rows[[row_index]] <- tibble(criterion = meta$criterion, label = meta$label, type = meta$type, 
            max_points = meta$max_points, weighted_share_percent = meta$weighted_share_percent, invariant = meta$invariant, 
            pair_id = def$pair_id, advanced_vs_control = def$advanced_vs_control, comparison = def$comparison, 
            arm_a = def$arm_a, arm_b = def$arm_b, paired_n = 20L, nonzero_pairs = nonzero, arm_a_mean = mean(first), 
            arm_b_mean = mean(second), mean_difference = mean(d), difference_percent_of_criterion_max = 100 * 
                mean(d)/meta$max_points, weighted_total_contribution_difference = 100 * meta$normalized_weight * 
                mean(d)/meta$max_points, improved_pairs = sum(d > 0), tied_pairs = sum(d == 0), worsened_pairs = sum(d < 
                0), test_method = test_method, test_statistic = test_statistic, effect_size = effect, 
            raw_p_value = raw_p)
        row_index <- row_index + 1L
    }
}

pairwise <- mutate(ungroup(mutate(group_by(ungroup(mutate(group_by(bind_rows(pairwise_rows), criterion), 
    holm_p_within_criterion_all_10 = ifelse(invariant, NA_real_, p.adjust(raw_p_value, method = "holm")))), 
    pair_id), holm_p_across_criteria_same_pair = ifelse(invariant, NA_real_, p.adjust(raw_p_value, method = "holm")))), 
    holm_p_across_all_70 = NA_real_)

pairwise$holm_p_across_all_70[!pairwise$invariant] <- p.adjust(pairwise$raw_p_value[!pairwise$invariant], 
    method = "holm")

advanced_control <- mutate(ungroup(mutate(group_by(filter(pairwise, advanced_vs_control), criterion), 
    holm_p_within_criterion_six = ifelse(invariant, NA_real_, p.adjust(raw_p_value, method = "holm")))), 
    holm_p_across_all_42 = NA_real_)

advanced_control$holm_p_across_all_42[!advanced_control$invariant] <- p.adjust(advanced_control$raw_p_value[!advanced_control$invariant], 
    method = "holm")

pairwise <- mutate(left_join(pairwise, select(omnibus, criterion, omnibus_holm_p = holm_p_across_variable_criteria, 
    omnibus_significant = significant_after_holm), by = "criterion"), hierarchical_posthoc_significant = omnibus_significant & 
    holm_p_within_criterion_all_10 < 0.05, globally_significant_all_70 = !is.na(holm_p_across_all_70) & 
    holm_p_across_all_70 < 0.05)

omnibus_table <- transmute(arrange(omnibus, invariant, holm_p_across_variable_criteria), Criterion = label, 
    `Specialist weight, %` = fmt(weighted_share_percent, 1), Status = ifelse(invariant, "Invariant", 
        "Variable"), `Friedman/Cochran Q` = fmt(statistic, 2), `Permutation p` = fmt_p(permutation_p_value), 
    `Holm-adjusted p` = fmt_p(holm_p_across_variable_criteria))

significant_posthoc <- transmute(left_join(filter(pairwise, hierarchical_posthoc_significant), select(advanced_control, 
    criterion, comparison, holm_p_across_all_42), by = c("criterion", "comparison")), Criterion = label, 
    Comparison = comparison, `Mean scores` = paste0(fmt(arm_a_mean, 2), " vs ", fmt(arm_b_mean, 2)), 
    `Mean difference` = fmt(mean_difference, 2), `Weighted-total contribution, points` = fmt(weighted_total_contribution_difference, 
        2), `Improved/tied/worsened` = paste(improved_pairs, tied_pairs, worsened_pairs, sep = "/"), 
    `Raw p` = fmt_p(raw_p_value), `Holm p within criterion` = fmt_p(holm_p_within_criterion_all_10), 
    `Holm p across 42 advanced-control tests` = fmt_p(holm_p_across_all_42))

write_csv(variation, file.path(output_dir, "criterion_variation_and_weights.csv"))

write_csv(descriptives, file.path(output_dir, "criterion_descriptives_by_configuration.csv"))

write_csv(omnibus, file.path(output_dir, "criterion_omnibus_tests.csv"))

write_csv(pairwise, file.path(output_dir, "criterion_all_pairwise_tests.csv"))

write_csv(advanced_control, file.path(output_dir, "criterion_advanced_vs_control_tests.csv"))

write_csv(omnibus_table, file.path(output_dir, "TABLE_S4_criterion_omnibus.csv"))

write_csv(significant_posthoc, file.path(output_dir, "TABLE_S5_significant_criterion_posthoc.csv"))

sig_omnibus <- filter(omnibus, significant_after_holm)

sig_hierarchical <- filter(pairwise, hierarchical_posthoc_significant)

sig_all_70 <- filter(pairwise, globally_significant_all_70)

sig_advanced_42 <- filter(advanced_control, !is.na(holm_p_across_all_42) & holm_p_across_all_42 < 0.05)

report <- c("# Criterion-level analysis", "", "## Methods", "", paste0("Each of the 14 rubric criteria was evaluated as a repeated outcome across the five configurations, with vignette as the paired block. Seven criteria were invariant and were not testable. For the seven variable criteria, Friedman statistics (equivalent to Cochran's Q for the binary criterion) were evaluated with 100,000 within-vignette permutations and Holm-corrected across seven omnibus tests. For criteria significant at the omnibus stage, all 10 paired model comparisons used exact tests with Holm correction within that criterion. As a stricter sensitivity analysis, Holm correction was also applied across all 70 testable criterion-by-model comparisons and across the 42 advanced-versus-control comparisons. Because each specialist weight is a positive constant within a criterion, weighting changes the criterion's contribution to the composite but not its criterion-level p-value."), 
    "", "## Omnibus results", "", md_table(omnibus_table), "", if (!nrow(sig_omnibus)) {
        "No criterion differed significantly among configurations after Holm correction across the seven variable criteria."
    } else {
        paste0("After Holm correction, ", paste(sig_omnibus$label, collapse = "; "), " differed significantly among the five configurations.")
    }, "", "## Post-hoc results", "", if (!nrow(sig_hierarchical)) {
        "No model-to-model comparison remained significant in the hierarchical post-hoc analysis."
    } else {
        md_table(significant_posthoc)
    }, "", if (!nrow(sig_all_70)) {
        "No comparison survived the stricter Holm correction across all 70 criterion-by-model tests."
    } else {
        paste0(nrow(sig_all_70), " comparison(s) survived Holm correction across all 70 criterion-by-model tests.")
    }, "", if (!nrow(sig_advanced_42)) {
        "No advanced-versus-control criterion comparison survived Holm correction across all 42 such tests."
    } else {
        paste0("One advanced-versus-control criterion comparison survived Holm correction across all 42 such tests: ", 
            sig_advanced_42$label, ", ", sig_advanced_42$comparison, " (adjusted p=", fmt(sig_advanced_42$holm_p_across_all_42, 
                3), ").")
    })

writeLines(enc2utf8(report), file.path(output_dir, "CRITERION_LEVEL_REPORT.md"), useBytes = TRUE)

qc <- tibble(check = c("Fourteen criteria represented", "Seven criteria variable and seven invariant", 
    "All variable omnibus tests use 20 paired blocks", "Ten model pairs per criterion", "Six advanced-versus-control pairs per criterion", 
    "All variable pairwise tests use 20 paired observations", "All multiplicity-adjusted p-values lie in [0,1]", 
    "Weighting is a positive criterion-wise scaling"), passed = c(nrow(variation) == 14, sum(!variation$invariant) == 
    7 && sum(variation$invariant) == 7, sum(!omnibus$invariant) == 7, nrow(pairwise) == 140, nrow(advanced_control) == 
    84, all(pairwise$paired_n[!pairwise$invariant] == 20), all(c(omnibus$holm_p_across_variable_criteria[!omnibus$invariant], 
    pairwise$holm_p_within_criterion_all_10[!pairwise$invariant], pairwise$holm_p_across_all_70[!pairwise$invariant], 
    advanced_control$holm_p_across_all_42[!advanced_control$invariant]) >= 0 & c(omnibus$holm_p_across_variable_criteria[!omnibus$invariant], 
    pairwise$holm_p_within_criterion_all_10[!pairwise$invariant], pairwise$holm_p_across_all_70[!pairwise$invariant], 
    advanced_control$holm_p_across_all_42[!advanced_control$invariant]) <= 1), all(variation$specialist_weight > 
    0)))

write_csv(qc, file.path(output_dir, "criterion_level_QC.csv"))

if (!all(qc$passed)) stop("Criterion-level QC failed: ", paste(qc$check[!qc$passed], collapse = "; "))

cat("Criterion-level analysis completed successfully.\n")

cat("Variable criteria: 7; invariant criteria: 7.\n")

cat("Holm-significant omnibus criteria: ", nrow(sig_omnibus), ".\n", sep = "")

if (nrow(sig_omnibus)) {
    cat("Significant omnibus criteria: ", paste(sig_omnibus$label, collapse = "; "), ".\n", sep = "")
}

cat("Hierarchical Holm-significant post-hoc pairs: ", nrow(sig_hierarchical), ".\n", sep = "")

cat("Globally Holm-significant pairs across all 70: ", sum(pairwise$globally_significant_all_70, na.rm = TRUE), 
    ".\n", sep = "")

cat("Holm-significant advanced-versus-control pairs across all 42: ", nrow(sig_advanced_42), ".\n", sep = "")

cat("Report: ", file.path(output_dir, "CRITERION_LEVEL_REPORT.md"), "\n", sep = "")
