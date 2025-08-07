### Project Info

- this project is geared toward vector store management via a rails app.
    - features:
        - add/remove vector stores in a postgres db
        - provide repo url to vectorize into your postgres db
        - attach files and auto-detect file types for choosing the correct embedding approach
        - name vector stores and attach specific content to it
        - maintain a cache of repos so between version releases we only embed new content.