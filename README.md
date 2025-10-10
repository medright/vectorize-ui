# README

## Project Overview
This application is built using Ruby on Rails and includes various components such as system dependencies, configuration settings, database management, and testing instructions. It also outlines services like job queues and cache servers, along with deployment instructions.

## Ruby Version
This project requires Ruby version 3.0 or higher.

## System Dependencies
- Ruby 3.0+
- PostgreSQL (for database management)
- Bundler (for managing Ruby gems)

## Installation
1. **Clone the Repository:**  
   ```bash
   git clone <repository-url>
   cd <repository-directory>
   ```

2. **Install Dependencies:**  
   Typically, Ruby applications use Bundler to manage dependencies. You can install them using:
   ```bash
   bundle install
   ```

3. **Database Setup:**  
   If the application uses a database, you might need to create and migrate the database:
   ```bash
   rails db:create
   rails db:migrate
   ```

4. **Run the Application:**  
   Start the application using:
   ```bash
   rails server
   ```

## Usage
To run the application, use the following command:
```bash
rails server
```

Access the application via a web browser at `http://localhost:3000`. Follow any specific instructions provided in the UI for navigating and using the features.

## Development Environment Configuration
- Code changes take effect immediately without server restart.
- Full error reports are shown for easier debugging.
- Action Controller caching is disabled by default but can be toggled using `rails dev:cache`.
- Uploaded files are stored on the local file system.
- Mailer is configured to use `localhost` for generated links.
- Raises an error on page load if there are pending migrations.## Vector Store Management
This application includes functionality for creating and managing vector stores. Users can perform operations such as:
- Creating new vector stores
- Searching existing vector stores
- Viewing details of specific vector stores

The application leverages PostgreSQL's vector capabilities for efficient storage and retrieval of vector data.
## Setting Up PostgreSQL with pgvector

To use the vector store functionality, you need to set up the `pgvector` extension in your PostgreSQL database. Follow these steps:

1. **Install the pgvector extension:**  
   You can install the `pgvector` extension by running the following command in your PostgreSQL database:
   ```sql
   CREATE EXTENSION IF NOT EXISTS vector;
   ```

2. **Verify the installation:**  
   To ensure that the extension has been installed correctly, you can run:
   ```sql
   SELECT * FROM pg_extension WHERE extname = 'vector';
   ```
   This should return a row indicating that the `pgvector` extension is installed.

3. **Database Configuration:**  
   Make sure your `database.yml` file is configured to use PostgreSQL and that the database user has the necessary permissions to create extensions.

After setting up the `pgvector` extension, you can proceed with the application setup as described in the installation instructions.