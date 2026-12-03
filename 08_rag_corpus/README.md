# RAG corpus

`rag_corpus_pmids.csv` lists the documents in the knowledge base of the Advanced System Prompt + RAG configuration: PubMed ID, first author, title, journal, year, DOI and article type, plus the file name used in the knowledge base (`<PMID>.txt`). Bibliographic details were retrieved from PubMed. Full texts are not redistributed.

PMID 31697458 is a CADTH Rapid Response Report (NCBI Bookshelf) that the PubMed article lookup did not return; its details are taken from the document header.

Retrieval settings are in `../07_agent_configuration/agent_configuration.json`.
