# CASSIE Figures 2 and 3 with full configuration labels at 300 dpi.
# Status: Figure export.

suppressPackageStartupMessages({
    library(ggplot2)
    library(dplyr)
    library(tidyr)
    library(patchwork)
})

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "07_figures/results"
round2_results <- if (length(args) >= 2L) args[2] else NULL
round2 <- !is.null(round2_results)

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

input <- data_dir

arm_order <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", 
    "Advanced System Prompt + RAG")

arm_labels <- c("No\nScaffold", "Basic\nPrompt", "Advanced\nSystem\nPrompt", "Advanced\nSystem\nPrompt\n+ MCP", 
    "Advanced\nSystem\nPrompt\n+ RAG")

names(arm_labels) <- arm_order

stopifnot(identical(gsub("\n", " ", unname(arm_labels)), arm_order))

nlp_labels <- setNames(c("No Scaffold", "Basic Prompt", "Advanced System\nPrompt", "Advanced System\nPrompt + MCP", 
    "Advanced System\nPrompt + RAG"), arm_order)

stopifnot(identical(gsub("\n", " ", unname(nlp_labels)), arm_order))

rank_path <- if (round2) file.path(round2_results, "figure2_rank_frequencies.csv") else
    file.path(input, "weighted_rank_frequencies.csv")
rank_data <- read.csv(rank_path)
first_place_p <- if (round2) read.csv(file.path(round2_results, "first_place_inference.csv"))$exact_multinomial_p else 0.119
rank_subtitle <- if (round2) "Ranks based on the three-clinician weighted composite" else
    "Ranks based on specialist-weighted scores"

rank_data$condition <- factor(rank_data$condition, levels = arm_order)

stopifnot(nrow(rank_data) == 25, !anyNA(rank_data$condition), all(tapply(rank_data$frequency, rank_data$condition, 
    sum) == 20))

rank_data$rank_label <- factor(paste("Rank", rank_data$rank), levels = paste("Rank", 5:1))

rank_palette <- c(`Rank 1` = "#1B5E20", `Rank 2` = "#66A061", `Rank 3` = "#D8C45A", `Rank 4` = "#DD8452", 
    `Rank 5` = "#A63D40")

first_place <- rank_data$frequency[rank_data$rank == 1][order(rank_data$condition[rank_data$rank == 1])]

stopifnot(sum(first_place) == 20, length(first_place_p) == 1, is.finite(first_place_p))

fig2 <- ggplot(rank_data, aes(condition, frequency, fill = rank_label)) + geom_col(width = 0.72, color = "white", 
    linewidth = 0.3) + scale_fill_manual(values = rank_palette, breaks = paste("Rank", 1:5), name = "Within-vignette rank") + 
    scale_x_discrete(labels = arm_labels, drop = FALSE) + scale_y_continuous(breaks = seq(0, 20, 5), 
    expand = expansion(mult = c(0, 0.03))) + labs(title = "Within-vignette rankings by CASSIE configuration", 
    subtitle = rank_subtitle, x = NULL, y = "Fractional frequency across 20 vignettes", 
    caption = sprintf("n = 20 vignettes; exact multinomial p = %.3f.", first_place_p)) + theme_minimal(base_size = 14, base_family = "Helvetica") + 
    theme(panel.grid.minor = element_blank(), panel.grid.major.x = element_blank(), axis.title.y = element_text(face = "bold", 
        size = 15, margin = margin(r = 10)), axis.text.x = element_text(size = 14.5, color = "#222222", 
        lineheight = 0.98, margin = margin(t = 9)), axis.text.y = element_text(size = 14, color = "#222222"), 
        plot.title = element_text(face = "bold", size = 17.5), plot.subtitle = element_text(size = 13.5, 
            color = "#4B5563", margin = margin(b = 12)), plot.caption = element_text(size = 11.5, color = "#4B5563", 
            hjust = 0, margin = margin(t = 10)), legend.position = "bottom", legend.title = element_text(size = 12.5), 
        legend.text = element_text(size = 12.5), legend.margin = margin(t = 7, b = 1), plot.margin = margin(12, 
            16, 12, 12))

export <- function(plot, stem, width, height) {
    for (ext in c("png", "tiff", "pdf")) {
        extra <- if (ext == "tiff") 
            list(compression = "lzw")
        else if (ext == "pdf") 
            list(useDingbats = FALSE)
        else list()
        do.call(ggsave, c(list(filename = file.path(out, paste0(stem, ".", ext)), plot = plot, width = width, 
            height = height, units = "in", dpi = 300, bg = "white", device = if (ext == "pdf") grDevices::pdf else ext), 
            extra))
    }
}

# Give archived exports their own name, so the earlier mode cannot overwrite
# the shipped Round 2 figure or the matching plot data.
figure2_stem <- if (round2) "CASSIE_Figure_2_300dpi_full_configuration_names" else
    "CASSIE_Figure_2_archived_300dpi_full_configuration_names"
export(fig2, figure2_stem, 9.5, 6.6)

if (round2) {
    message("Exported Round 2 Figure 2.")
    quit(save = "no", status = 0L)
}

d <- read.csv(file.path(input, "cassie_integrated_nlp_metrics.csv"))

d$condition <- factor(d$condition, levels = arm_order)

d <- d[order(d$vignette, d$condition), ]

metrics <- c("fkgl", "smog", "gpt2_perplexity", "word_count", "mtld")

titles <- c("FKGL", "SMOG", "GPT-2 perplexity", "Word count", "MTLD")

units <- c("Grade level", "Grade level", "Perplexity", "Words", "MTLD units")

omnibus <- read.csv(file.path(input, "linguistic_5_omnibus.csv"))

omnibus <- omnibus[match(metrics, omnibus$metric), ]

stopifnot(nrow(d) == 100, !anyNA(d$condition), all(table(d$condition) == 20), all(vapply(d[metrics], 
    function(x) all(is.finite(x)), logical(1))), max(abs(p.adjust(omnibus$p, "holm") - omnibus$p_holm_5)) < 
    1e-12, omnibus$p_holm_5[omnibus$metric == "word_count"] == 0.007)

palette <- c(`No Scaffold` = "#4D4D4D", `Basic Prompt` = "#4E79A7", `Advanced System Prompt` = "#59A14F", 
    `Advanced System Prompt + MCP` = "#F28E2B", `Advanced System Prompt + RAG` = "#B07AA1")

plot_data <- pivot_longer(select(d, vignette, condition, all_of(metrics)), all_of(metrics), names_to = "metric", 
    values_to = "value")

make_panel <- function(i) {
    z <- filter(plot_data, metric == metrics[i])
    pval <- omnibus$p_holm_5[i]
    p_label <- if (pval < 0.001) 
        "Holm p < 0.001"
    else sprintf("Holm p = %.3f", pval)
    ggplot(z, aes(condition, value, group = vignette)) + geom_line(color = "#BDBDBD", linewidth = 0.35, 
        alpha = 0.55) + geom_boxplot(aes(fill = condition, group = condition), width = 0.52, alpha = 0.42, 
        outlier.shape = NA, color = "#333333", linewidth = 0.48) + geom_point(aes(color = condition), 
        position = position_jitter(width = 0.055, height = 0, seed = 20261119 + i), size = 1.65, alpha = 0.76) + 
        scale_x_discrete(labels = nlp_labels, drop = FALSE, expand = expansion(add = c(0.8, 0.8))) + 
        scale_y_continuous(expand = expansion(mult = c(0.06, 0.16))) + scale_fill_manual(values = palette, 
        guide = "none") + scale_color_manual(values = palette, guide = "none") + labs(title = titles[i], 
        subtitle = p_label, x = NULL, y = units[i]) + theme_classic(base_family = "Helvetica", base_size = 13.5) + 
        theme(plot.title = element_text(face = "bold", size = 16, margin = margin(b = 4)), plot.subtitle = element_text(size = 13.5, 
            margin = margin(b = 8)), axis.text.x = element_text(size = 13.5, color = "#222222", lineheight = 0.97, 
            margin = margin(t = 8), angle = 55, hjust = 1, vjust = 1), axis.text.y = element_text(size = 13, 
            color = "#222222"), axis.title.y = element_text(size = 14, margin = margin(r = 8)), plot.margin = margin(10, 
            12, 10, 10))
}

panels <- lapply(seq_along(metrics), make_panel)

fig3 <- panels[[1]] + panels[[2]] + panels[[3]] + panels[[4]] + panels[[5]] + plot_layout(design = "AABB\nCCDD\n#EE#") + 
    plot_annotation(theme = theme(plot.background = element_rect(fill = "white", color = NA)))

export(fig3, "CASSIE_Figure_3_300dpi_full_configuration_names", 9.5, 12.4)

write.csv(rank_data, file.path(out, "figure2_archived_plot_data.csv"), row.names = FALSE)

write.csv(plot_data, file.path(out, "figure3_plot_data.csv"), row.names = FALSE)

writeLines(c("PASS: Figure 2 uses the existing 25 rank-frequency records, 20 vignettes per configuration.", 
    "PASS: first-place frequencies sum to 20.", "PASS: Figure 3 uses all 100 original records for each of five metrics.", 
    "PASS: Figure 3 annotations use the corrected five-outcome Holm family; word count p = 0.007.", "PASS: multiline axis labels contain each complete manuscript configuration name."), 
    file.path(out, "data_checks.txt"))

cat("Archived Figure 2 and Figure 3 exported as PNG and TIFF at 300 dpi, plus vector PDF.\n")
