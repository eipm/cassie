# Round 2 clinical analysis. Run from the statistical analysis package:
# Rscript run_analysis.R round2 /path/to/judge_item_scores_100_transcripts_uniform_citation.csv [output_directory]
# The uniform-citation CSV is supplied separately. The packaged scores and
# earlier run modes remain the source for the bibliography-assisted analysis.
# The workflow starts with saved ratings and makes no evaluator API calls.

run_round2 <- function(root, scores_path, out) {
    # Reuse the original statistical functions without running legacy drivers.
    load_functions <- function(script, names) {
        target <- parent.frame()
        for (expr in parse(file.path(root, script))) {
            if (is.call(expr) && identical(expr[[1]], as.name("<-")) &&
                is.symbol(expr[[2]]) && as.character(expr[[2]]) %in% names) {
                eval(expr, envir = target)
            }
        }
        stopifnot(all(vapply(names, exists, logical(1), envir = target, inherits = FALSE)))
    }
    load_functions("04_score_sensitivity/R/03_exact_tie_contrasts.R", c("exact_sr", "rbboot"))
    load_functions("06_averaged_weights/R/averaged_weight_statistics.R",
                   c("friedman_vectorized", "permutations"))
    load_functions("04_score_sensitivity/R/01_packet_agreement.R", c("iccA1", "kappa"))

    data_dir <- file.path(root, "06_averaged_weights", "data")
    weights <- read.csv(file.path(data_dir, "averaged_weights.csv"))
    archived <- read.csv(file.path(data_dir, "inputs", "archived_LLM_item_scores.csv"))
    uniform <- read.csv(scores_path)
    matched <- read.csv(file.path(data_dir, "inputs", "matched_item_scores.csv"))

    arms <- c("NoScaffold", "Basic", "Advanced", "MCP", "RAG")
    conditions <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt",
                    "Advanced System Prompt + MCP", "Advanced System Prompt + RAG")
    vignettes <- sprintf("V%02d", 1:20)
    design <- expand.grid(vignette = vignettes, condition = conditions, stringsAsFactors = FALSE)
    criteria <- weights$criterion
    citation <- "citation_accuracy_relevance"
    make_key <- function(vignette, condition) paste(vignette, condition, sep = "|")
    design_key <- make_key(design$vignette, design$condition)

    order_scores <- function(data, key) {
        stopifnot(identical(sort(key), sort(design_key)), all(criteria %in% names(data)))
        items <- as.matrix(data[match(design_key, key), criteria])
        stopifnot(is.numeric(items), all(is.finite(items)), all(items == floor(items)),
                  all(items >= 0), all(sweep(items, 2, weights$scale_max, "-") <= 0))
        items
    }

    old_items <- order_scores(archived, make_key(archived$vignette, archived$condition))
    uniform_key <- make_key(uniform$vignette, conditions[match(uniform$arm, arms)])
    items <- order_scores(uniform, uniform_key)
    changed <- which(items != old_items, arr.ind = TRUE)
    if (nrow(changed) == 0L || any(colnames(items)[changed[, "col"]] != citation) ||
        any(design$condition[changed[, "row"]] != conditions[5])) {
        stop("Supply the Round 2 CSV: changes from the archive must be confined to RAG citation ratings.")
    }

    dir.create(out, recursive = TRUE, showWarnings = FALSE)
    save_table <- function(data, name) {
        write.csv(data, file.path(out, paste0(name, ".csv")), row.names = FALSE)
    }
    save_table(data.frame(design[changed[, "row"], ], archived = old_items[changed],
                          uniform = items[changed]), "citation_rating_changes")

    make_matrix <- function(x) matrix(x, nrow = length(vignettes),
                                     dimnames = list(vignettes, conditions))
    integer_weights <- weights$average_normalized_integer_weight
    # All rubric maxima divide 6, so composite units are exact integers.
    stopifnot(all(6 %% weights$scale_max == 0))
    composite <- function(ratings, w = integer_weights) {
        make_matrix(ratings %*% (w * (6 / weights$scale_max)))
    }
    units <- composite(items)
    denominator <- 6 * sum(integer_weights)
    to_points <- 100 / denominator
    scores <- units * to_points
    # The input CSV also carries rounded scores. Compute from the item ratings.
    save_table(data.frame(design, score_100 = as.vector(scores)), "case_composite_scores")
    save_table(data.frame(condition = conditions, mean = colMeans(scores),
                          sd = apply(scores, 2, sd), q1 = apply(scores, 2, quantile, 0.25),
                          median = apply(scores, 2, median), q3 = apply(scores, 2, quantile, 0.75)),
               "composite_descriptives")

    pairs <- t(combn(seq_along(conditions), 2))
    planned <- pairs[, 1] <= 2 & pairs[, 2] >= 3
    paired_tests <- function(m, scale = 1, bootstrap = FALSE) {
        if (bootstrap) {
            n <- nrow(m)
            set.seed(4628459L)
            index <- matrix(sample.int(n, n * 50000L, replace = TRUE), nrow = n)
        }
        tests <- lapply(seq_len(nrow(pairs)), function(i) {
            a <- pairs[i, 1]
            b <- pairs[i, 2]
            v <- m[, b] - m[, a]
            diff <- v * scale
            exact <- exact_sr(v)
            row <- data.frame(reference = conditions[a], comparison = conditions[b],
                              advanced_vs_control = planned[i], mean_difference = mean(diff),
                              higher = sum(v > 0), tied = sum(v == 0), lower = sum(v < 0),
                              raw_p = exact[["p"]], rank_biserial = exact[["r"]])
            if (bootstrap) {
                ci <- quantile(colMeans(matrix(diff[index], nrow = n)), c(0.025, 0.975), type = 6)
                effect_ci <- if (planned[i]) rbboot(v, 20260910L + i) else c(NA, NA)
                row$mean_ci_low <- ci[1]
                row$mean_ci_high <- ci[2]
                row$effect_ci_low <- effect_ci[1]
                row$effect_ci_high <- effect_ci[2]
            }
            row
        })
        tests <- do.call(rbind, tests)
        tests$holm_all10 <- p.adjust(tests$raw_p, "holm")
        tests$holm_advanced_control6 <- NA_real_
        tests$holm_advanced_control6[planned] <- p.adjust(tests$raw_p[planned], "holm")
        tests
    }

    omnibus <- function(m, name, seed = 20261126L) {
        data.frame(analysis = name, n_cases = nrow(m), friedman_vectorized(m, seed = seed))
    }
    save_table(rbind(omnibus(units, "five_configurations"),
                     omnibus(units[, 3:5], "three_advanced", seed = 20261127L)),
               "composite_omnibus")
    save_table(paired_tests(units, to_points, bootstrap = TRUE), "composite_contrasts")

    citation_index <- match(citation, criteria)
    no_citation_weights <- replace(integer_weights, citation_index, 0)
    invariant <- apply(items, 2, function(x) length(unique(x)) == 1L)
    invariant_weights <- replace(integer_weights, invariant, 0)
    variants <- list(
        bibliography_assisted = list(m = composite(old_items), scale = to_points),
        omit_citation = list(m = composite(items, no_citation_weights),
                             scale = 100 / (6 * sum(no_citation_weights))),
        omit_T5 = list(m = units[rownames(units) != "V15", ], scale = to_points),
        omit_invariant = list(m = composite(items, invariant_weights),
                              scale = 100 / (6 * sum(invariant_weights)))
    )
    save_table(do.call(rbind, lapply(names(variants), function(name) {
        z <- variants[[name]]
        omnibus(z$m, name)
    })), "composite_sensitivity_omnibus")
    save_table(do.call(rbind, lapply(names(variants), function(name) {
        z <- variants[[name]]
        data.frame(analysis = name, paired_tests(z$m, z$scale))
    })), "composite_sensitivity_contrasts")
    reduced <- variants$omit_invariant$m * variants$omit_invariant$scale
    save_table(data.frame(condition = conditions, mean = colMeans(scores), sd = apply(scores, 2, sd),
                          reduced_mean = colMeans(reduced), reduced_sd = apply(reduced, 2, sd),
                          removed_points = (units - variants$omit_invariant$m)[1] * to_points,
                          retained_weight_fraction = sum(invariant_weights) / sum(integer_weights)),
               "invariant_criteria_sensitivity")

    n_cases <- length(vignettes)
    n_arms <- length(conditions)
    rank_points <- t(apply(units, 1, rank, ties.method = "average"))
    rank_frequencies <- matrix(0, n_arms, n_arms)
    for (i in seq_len(n_cases)) {
        first <- rank(-units[i, ], ties.method = "min")
        last <- rank(-units[i, ], ties.method = "max")
        for (j in seq_len(n_arms)) {
            slots <- first[j]:last[j]
            rank_frequencies[slots, j] <- rank_frequencies[slots, j] + 1 / length(slots)
        }
    }
    stopifnot(all(abs(colSums(rank_frequencies) - n_cases) < 1e-10),
              all(abs(colSums(rank_frequencies * (n_arms:1)) - colSums(rank_points)) < 1e-10))
    counts <- colSums(rank_points == n_arms)
    stopifnot(sum(counts) == n_cases)
    expected <- n_cases / n_arms
    observed <- sum((counts - expected)^2 / expected)
    grid <- as.matrix(expand.grid(rep(list(0:n_cases), n_arms - 1L)))
    grid <- cbind(grid, n_cases - rowSums(grid))
    grid <- grid[grid[, n_arms] >= 0, , drop = FALSE]
    tail <- rowSums((grid - expected)^2 / expected) >= observed - 1e-12
    log_probability <- lgamma(n_cases + 1) - rowSums(lgamma(grid + 1)) - n_cases * log(n_arms)
    save_table(data.frame(condition = conditions, first_place = counts,
                          total_rank_points = colSums(rank_points)), "rank_summary")
    save_table(data.frame(pearson_chi_square = observed, exact_multinomial_p = sum(exp(log_probability[tail]))),
               "first_place_inference")
    save_table(paired_tests(2 * rank_points, 0.5), "rank_point_contrasts")
    save_table(data.frame(condition = rep(conditions, each = n_arms), rank = seq_len(n_arms),
                          frequency = as.vector(rank_frequencies)), "figure2_rank_frequencies")

    variable <- criteria[!invariant]
    item_omnibus <- do.call(rbind, lapply(variable, function(k) omnibus(make_matrix(items[, k]), k)))
    names(item_omnibus)[1] <- "criterion"
    item_omnibus$holm_across_variable_criteria <- p.adjust(item_omnibus$permutation_p, "holm")
    save_table(item_omnibus, "criterion_omnibus")
    item_contrasts <- lapply(variable, function(k) data.frame(criterion = k, paired_tests(make_matrix(items[, k]))))
    item_contrasts <- do.call(rbind, item_contrasts)
    selected <- item_contrasts$advanced_vs_control
    item_contrasts$holm_across_advanced_control42 <- NA_real_
    item_contrasts$holm_across_advanced_control42[selected] <- p.adjust(item_contrasts$raw_p[selected], "holm")
    save_table(item_contrasts, "criterion_contrasts")

    # The clinician item ratings stay fixed. Join the uniform LLM item ratings
    # to the same ten packets by vignette, condition, and criterion.
    judge <- matched$rater == "LLM_judge"
    judge_rows <- match(make_key(matched$vignette[judge], matched$condition[judge]), design_key)
    criterion_index <- match(matched$criterion, criteria)
    stopifnot(!anyNA(judge_rows), !anyNA(criterion_index),
              all(matched$scale_max == weights$scale_max[criterion_index]))
    matched$score[judge] <- items[cbind(judge_rows, criterion_index[judge])]
    save_table(matched, "matched_item_scores")
    rater_pairs <- list(c("Rater_A", "LLM_judge"), c("Rater_B", "LLM_judge"), c("Rater_A", "Rater_B"))
    rater_paired <- lapply(rater_pairs, function(pair) merge(
        matched[matched$rater == pair[1], ], matched[matched$rater == pair[2], ],
        by = c("packet_code", "vignette", "condition", "criterion", "scale_max"),
        suffixes = c("_first", "_second")))
    stopifnot(all(vapply(rater_paired, nrow, integer(1)) == 140L))
    pair_names <- vapply(rater_pairs, paste, character(1), collapse = " minus ")
    common_weights <- list(combined = integer_weights, RJ = weights$RJ_raw)
    agreement <- function(d, w) {
        coefficient <- w[match(d$criterion, criteria)] * (6 / d$scale_max)
        a <- tapply(d$score_first * coefficient, d$packet_code, sum)
        b <- tapply(d$score_second * coefficient, d$packet_code, sum)
        diff <- (a - b) * 100 / (6 * sum(w))
        data.frame(n_transcripts = length(a), n_vignettes = length(unique(d$vignette)),
                   icc = iccA1(cbind(a, b), conf = FALSE)[["icc"]],
                   mean_signed_difference = mean(diff), mean_absolute_difference = mean(abs(diff)))
    }
    common <- do.call(rbind, lapply(names(common_weights), function(name) {
        do.call(rbind, Map(function(d, pair) {
            data.frame(pair, weight_scheme = name, agreement(d, common_weights[[name]]))
        }, rater_paired, pair_names))
    }))
    save_table(rbind(common,
                     data.frame(pair = pair_names[1], weight_scheme = "Rater_A",
                                agreement(rater_paired[[1]], weights$Rater_A_raw)),
                     data.frame(pair = pair_names[2], weight_scheme = "Rater_B",
                                agreement(rater_paired[[2]], weights$Rater_B_raw))),
               "matched_composite_agreement")
    save_table(do.call(rbind, Map(function(d, pair) {
        do.call(rbind, lapply(split(d, d$criterion), function(z) {
            data.frame(pair, criterion = z$criterion[1], max_score = z$scale_max[1],
                       exact_n = sum(z$score_first == z$score_second), n = nrow(z),
                       kappa = kappa(z$score_first, z$score_second, z$scale_max[1]))
        }))
    }, rater_paired, pair_names)), "matched_criterion_agreement")
    matched$exact_units <- matched$score * integer_weights[criterion_index] * (6 / matched$scale_max)
    matched_composites <- aggregate(exact_units ~ rater + vignette + condition + packet_code, matched, sum)
    matched_composites$score_100 <- matched_composites$exact_units * to_points
    matched_composites$rank_points <- ave(matched_composites$exact_units,
                                        matched_composites$rater, matched_composites$vignette, FUN = rank)
    save_table(matched_composites, "matched_case_composites")
    save_table(aggregate(rank_points ~ rater + condition, matched_composites, sum), "matched_rank_points")
}
